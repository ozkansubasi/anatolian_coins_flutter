"""Main Recognition Service — DINOv3 + SAM2 (Faz A, 2026-08-24).

Pipeline per side: image -> SAM2 segment (isolate coin, neutralize bg) -> quality
metrics (detection + sharpness) -> DINOv3-base embedding -> FAISS search.
Fusion is PER-SIDE + article-level (Faz A fix): each side is searched separately
and article scores are combined 0.45*obverse + 0.55*reverse (reverse is more
discriminative on ancient coins). The old (obv+rev)/2 embedding average capped
exact-match scores at ~0.8 and washed out the reverse signal.

Also new in Faz A:
- confidence threshold: results below MIN_CONF are dropped, at most TOP_N returned,
  an empty list is allowed;
- reasoned fallback: no_match / no_match_reason (no_coin_detected |
  low_detail_surface | below_confidence) + ambiguous_match flag, with per-side
  quality metrics in the response (heavy patina / worn surface UX in the app).

Faz C (2026-09-28) — exact two-side scoring:
- Faz A fused an article from BOTH sides only when it appeared in both sides' top
  SEARCH_K hits; otherwise the single side it did appear in was used as-is. A type whose
  obverse is close but whose reverse is a different design (often outside the reverse
  top-K) therefore beat the true type that matched both sides (user report + measured).
- Now every candidate from either side is scored on BOTH sides exactly, against that
  article's own vectors of the matching face (obverse query vs 'on', reverse vs 'arka';
  both faces if the article lacks that face). The swapped assignment (photos taken the
  other way round) is scored too and the better one is kept. Single-side queries are
  unchanged. FUSION_MODE = 'legacy' restores Faz A behaviour (eval / rollback).

Faz D (2026-09-29) — local-feature verification:
- One global vector cannot tell whether a candidate is the SAME coin: the Price/Alexander
  family alone is 23% of the index and looks alike at 224 px. The top VERIFY_K candidates are
  now checked geometrically (SIFT on the query coin crop vs the candidate's catalog photos of
  the matching face, ratio test, RANSAC similarity -> inlier count). A verified candidate is
  promoted and gets a high confidence; when nothing verifies, confidence is capped and the
  answer is flagged as uncertain instead of claiming a match (Faz C: 57% confident-but-wrong
  on different coins of the same type). VERIFY_ENABLED = False restores Faz C.

Faz D2 (2026-09-29) — the same verification, fast: catalog SIFT features are read precomputed
from LF_DIR instead of being extracted per request (bit-identical results; see LF_DIR below).

Faz E (2026-09-29, AI1 — canlı) — coin-tuned embedding space:
- The stock DINOv3 vector carries lighting, patina, background and photo style as much as type
  identity. A linear map W learned on the catalog's own multi-specimen types (supervised
  contrastive, eval query photos held out) re-weights it toward type identity; optionally a
  fine-tuned encoder (ENCODER_CKPT). Index vectors are E·W (normalised), queries q·W.
- Confidence mapping DIST_LO/HI is re-calibrated by percentile matching to the old scale, and the
  cosine-unit constants (TIE_EPS, attribute bonuses) are scaled by EMB_SCALE. PROJ_PATH = None and
  ENCODER_CKPT = None restore Faz D exactly.

AI11 (2026-10-10) — the same face photographed twice: such a request is answered from the obverse photo
alone, exactly as a single photo, and flagged quality.same_face (see SAME_FACE_* below).

Interface (constructor, recognize(), response dict) stays backward compatible;
new response keys are additive. Index paths hardcoded so a simple `docker
restart` (no recreate) preserves pip installs + model caches.
Rollback: /opt/ai_service/app_patch/recognition.py.backup_fazA_*
"""
import json
import logging
import math
import os
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from typing import Dict, Any, Optional, Tuple

import numpy as np
import cv2
import faiss
import torch

logger = logging.getLogger(__name__)
cv2.setNumThreads(1)            # Faz D: parallelism comes from the verification workers

try:                            # AI12 / ADR-009: modern Turkish coin gate (off unless its flag file exists)
    from app.services import modern_kapi
except Exception as e:          # optional layer: a missing module must never break recognition
    modern_kapi = None
    logger.warning("AI12: modern_kapi not loaded, gate off: %s" % e)

try:                            # ADR-012 (2026-11): what tells the shortlist candidates apart (off unless its flag file exists)
    from app.services.distinguish import Distinguisher
except Exception as e:          # optional layer: a missing module must never break recognition
    Distinguisher = None
    logger.warning("ADR-012: distinguish not loaded, layer off: %s" % e)
try:                            # Lejant + portre (2026-11-25): ruler from the portrait side's legend (off unless flag)
    from app.services.lejant_okur import LejantOkur
except Exception as e:          # optional layer: a missing module (or paddleocr) must never break recognition
    LejantOkur = None
    logger.warning("lejant: module not loaded, layer off: %s" % e)

IMN = np.array([0.485, 0.456, 0.406], np.float32)
IST = np.array([0.229, 0.224, 0.225], np.float32)
META_PATH = "/app/index/metadata_dinov3.json"

# ---- Faz E: embedding space (AI1) ----
# Measured on Mac (scripts/ai1/, 150 pairs, pipeline identical to production: cos 1.00000):
#   different coin of same type (B) degraded @5 32.0% -> 53.3%, clean @5 44.7% -> 72.0%;
#   same photo degraded (A) @1 84.0% -> 92.0%; eval types fully held out: B deg @5 50-55%.
PROJ_PATH = "/app/index/proj_W_ft3p.npy"      # None -> stock DINOv3 space (Faz D)
# ft3 (2026-12-03): the ft1 recipe retrained on today's catalogue + the Rome reference images (20,583 classes).
# Snapshot check (487 queries, every layer): right type in the first 5 candidates 245 -> 266 of 326 seller photos and
# 54 -> 59 of 71 provincial ones, no wrong verification, same latency. The index vectors come from the 512 px copies
# the encoder was trained on. Rollback = the previous file (ft1 files stay in place under their own names).
# Report: NumisTR claudedocs/ai-ft3-veri-hacmi-2026-12-03.md
ENCODER_CKPT = "/app/models/encoder_ft3_ep5.pt"   # fine-tuned (last 4 blocks, SupCon + phone-like aug)
INDEX_PATH = "/app/index/coins_dinov3_ft3p.index" if PROJ_PATH else "/app/index/coins_dinov3_base.index"
EMB_SCALE = 5.267                             # ft3 ~= 1.106 * ft1 - 0.039 (percentile map, kalibre_ft3.json); ft1 was 4.762
DIST_LO, DIST_HI = (0.2311, 0.9157) if PROJ_PATH else (0.85, 0.98)   # cosine -> confidence (ft1: 0.2442, 0.8632)
SEARCH_K = 200                  # raw FAISS hits per side before article dedup (Faz C: 60 -> 200)
FUSION_MODE = 'exact'           # 'exact' (Faz C) | 'legacy' (Faz A: missing side skipped)
TOP_N = 5                       # max results returned (fewer is fine)
MIN_CONF = 0.30                 # below this a match is dropped
W_OBV, W_REV = 0.45, 0.55       # side weights when both sides matched an article
AMBIG_MARGIN = 0.05             # top1-top2 confidence margin for ambiguity flag
AMBIG_TOP = 0.50                # ambiguity only flagged when top1 below this

# ---- Asama 1: duplicate catalog records -> exact top ties (2026-09-16) ----
# The same photograph is attached to several catalog records (the same source
# catalogue was imported into three region categories), so FAISS returns bit-identical
# distances for all of them: ranking becomes arbitrary and up to five mutually
# exclusive answers were served at confidence 1.0, with the true record pushed out
# of TOP_N by its own copies.
# Measured 2026-09-16: 3040 of 48284 index vectors (6.30%) are byte-identical copies;
# 781 catalog records (11.0%) are affected. See
# claudedocs/ai-mukerrerlik-temizligi-plani-2026-09-16.md
# NOTE: ties are computed AFTER attribute re-ranking on purpose, so a tie that the
# collector's metal/weight/diameter already resolved is not reported as ambiguous.
# TIE_EPS is calibrated, not guessed: over 120 colliding + 120 clean records the top1-top2
# gap separates cleanly. Colliding: 82.5% exactly 0.0, a further 5.8% within 1e-3 (re-compressed
# near-duplicates that a byte hash cannot see), largest caught gap 0.000273. Clean: smallest gap
# 0.002138, p1 0.005450. 0.001 sits in the empty band between the two -> 88.3% of collisions
# caught, 0/120 false positives on clean records.
TIE_EPS = 0.001 * (EMB_SCALE if PROJ_PATH else 1.0)   # fused gap below which candidates are indistinguishable
TIE_CONF_CAP = 0.60             # confidence ceiling while tied (app: yellow band, above the 0.4 filter)
TIE_MIN = 2                     # this many tied candidates before ambiguity is declared
TIE_MAX_SHOW = 10               # a tied group is returned whole, up to this ceiling
SHARP_MIN = 25.0                # Laplacian variance on 224px crop; below = low detail
QUALITY_CONF = 0.50             # quality reasons only claimed when top conf below this

# ---- Faz D: local-feature verification (2026-09-29) ----
# Measured (150 pairs, phone-like degradation, separate container, scripts/ai_eval/eval_rerank.py):
#   same photo degraded (A): top-1 83.3% -> 90.0% (ceiling = candidate recall@20, 93.3%);
#   true-match inliers p1 338 / median ~1000; genuinely different coins never reached 100 in
#   5770 comparisons (every >=100 "error" was a parent/subtype record sharing the photo).
#   different coin of the same type (B): not helped (other dies) -> honest confidence instead.
VERIFY_ENABLED = True
VERIFY_K = 20                   # top candidates checked. K=10 was tried (150-pair simulation: same
                                # A/B) but dropped the user's real case (7337 sat at global rank ~11)
VERIFY_ROWS = 2                 # catalog photos per candidate face, closest to the query first
                                # (3 -> 2 for time; the query's own photo is the closest in practice)
VERIFY_SIZE = 512               # longer image side for SIFT
VERIFY_FEATURES = 1000
VERIFY_RATIO = 0.8              # Lowe ratio test
VERIFY_RANSAC_PX = 8.0
VERIFY_WORKERS = 4              # one per core; OpenCV itself single-threaded below (profiled:
                                # SIFT ~125 ms/photo is the cost; nested OpenCV threads oversubscribed)
VERIFIED_MIN = 150              # inliers (both faces) that verify a candidate on their own
# ... or a weaker but clearly singled-out match: one face well photographed, the other poor
# (user's photo-of-screen test 2026-09-28: obverse 112 + reverse 4 = 116 vs best rival 37).
# 150 pairs: no rule variant verified a wrong coin (siblings sharing the photo counted right).
VERIFIED_REL_MIN, VERIFIED_REL_RATIO = 80, 2.5
VERIFY_GROUP_RATIO = 2.0        # verified candidates within 1/2 of the best are promoted together
VERIFIED_CONF_LO, VERIFIED_CONF_HI, VERIFIED_INL_HI = 0.85, 1.0, 600
VERIFIED_REL_CONF = 0.80        # confidence when verified only by the relative rule
UNVERIFIED_CAP = 0.60           # ceiling when nothing verified (app: yellow band, above its 0.4 filter)
UNVERIFIED_REASON = 'ambiguous_match'   # app shows "best match may not be certain"

# ---- AI4 (2026-09-29): near candidates when nothing matches reliably ----
# When the two faces fused stay below MIN_CONF the answer used to be an empty list ("no reliable
# match") even if one face matched well (real coin 2026-09-28: obverse 0.91-0.93 vs Ephesus
# denarii, reverse spoilt by glare). The closest candidates now come back SEPARATELY as
# `near_matches` (never inside `matches`, so older apps behave exactly as before), each with the
# face that carries it: 'basis' both | obverse | reverse.
NEAR_N = 5
NEAR_MIN_CONF = 0.10            # below this even a "near" candidate is noise
MODERN_UNVERIFIED_MAX = 0.45    # AI12 K2-(ii): the modern-coin gate also runs on an UNVERIFIED top match below this
                                # (Ö1: a single modern-coin photo came back unverified 54%, top 0.30-0.58, median 0.38;
                                # gate capture on single photos 34.5% -> 72%; ~10% of live scans pay its +3-4 s)
BASIS_GAP = 0.30                # face-confidence gap that makes one face the basis
IMG_DIR = "/app/index/images"   # hardlinks of /opt/ai_service/data/training/train/images (same fs)

# ---- Faz D2 (2026-09-29): precomputed catalog features ----
# SIFT on each catalog photo cost ~133 ms and a two-face request checks up to 80 photos, so verification
# took 3.4-4.0 s of a ~8 s request. The features are now read from LF_DIR: one .npz per catalog photo,
# written by scripts/ai_eval/lf_onhesap.py with this module's own _lf_feats + lf_save, so they are
# bit-identical to computing them here (OpenCV's SIFT descriptors are whole numbers 0..255 held in float32;
# uint8 on disk is lossless, 300/300 photos measured). A photo without a file (added after the last
# precompute) is computed from the image exactly as before; LF_DIR = None restores Faz D.
LF_DIR = "/app/index/lf"

# ---- AI14 (2026-11-01): second pass with the coin turned ----
# The embedding is not rotation invariant and the catalog is upright, so a coin photographed at an angle can miss the
# candidate list while SIFT (rotation invariant) would verify it at once. When the first pass verifies nothing, the
# search and the verification run once more with the coin crop's embeddings at ROT_ANGLES added. Only a verified
# second pass replaces the answer (ROT_ADOPT): an unverified one is not evidence, the angles merely reshuffle look-alikes.
# Measurements: claudedocs/deploy/runbooks/2026-11-01-ai-aci-ikinci-tur.md
ROT_ENABLED = True
ROT_ANGLES = (45, 90, 135, 180, 225, 270, 315)
ROT_ADOPT = 'verified'          # 'verified' | 'always' (evaluation only)
ROT_MAX_ELAPSED = 15.0          # seconds already spent -> no second pass (the Joomla proxy gives up at 30)
ROT_FILL = (235, 235, 235)      # same as the background _segment paints

# ---- AI11 (2026-10-10): both photos show the same face ----
# The app cannot skip the reverse shot, so whoever photographs one face twice (a worn reverse, a book or a screen,
# a test) sends the same face in both slots. Faz C then judged "taken the other way round" on noise: the photo a
# little closer to the catalog obverse became the obverse and the other was scored against the catalog REVERSE,
# so the card read "Obverse 0% · Reverse 95%" one time and "Obverse 99% · Reverse 0%" the next (device test
# 2026-10-10; reproduced on 9 of 18 same-face pairs, never on a real pair); the ruler card compared an obverse
# photo with reverse dies ("may not be in our catalogue") and only one of the two photos was verified.
# Such a request is now answered from the obverse photo alone, exactly as a single photo, and quality.same_face
# tells the app that the second photo was not used. A real obverse + reverse pair must never be collapsed: (A) the
# two photos' coin crops have to match each other geometrically (RANSAC inliers; two different faces cannot, and
# the crop keeps a shared background or screen frame out — whole frames of real pairs reach 199), and unless that
# match is overwhelming, (B) both photos must also prefer the same face of the obverse photo's leading candidate.
SAME_FACE_INLIERS = 50          # A: inliers between the two photos' coin crops
SAME_FACE_INLIERS_SURE = 150    # A alone is enough from here on
SAME_FACE_GAP = 0.1106          # B (ft1: 0.10): cosine by which each photo prefers that face over the other one

# ---- Hedef 2 (2026-10-09): what the photo still tells when the exact type is not verified ----
# "No match" was the answer even when the portrait obviously showed, say, Marcus Aurelius (user). The nearest
# catalog records of the PORTRAIT photo vote for their ruler / dynasty / mint (weight exp((cos - cos_top) / HIER_T));
# a level is claimed only when one name holds the share below AND the photo is close enough to the catalog.
# Calibrated with the exact type held out (all its rows + every near-identical copy), phone-like degradation,
# 489 coins x obverse + reverse photo (scripts/ai_eval/eval_hukumdar.py, hukumdar_analiz2.py,
# claudedocs/ai-hukumdar-fizibilite-2026-10-09.md):
#   ruler   top 10, share >= 0.7, cos >= 0.60                  -> 17% of ruler coins named, 96.1% precision
#   dynasty top 30 obverse rows, share >= 0.7, cos >= 0.50       -> 36.7% at 95.5%
#   mint    top 10 obverse rows, share >= 0.8, cos >= 0.55       -> 19% at 95.7%
#   date    25-75 percentile of the top 20, shown when <= 100 y  -> 67% shown, 90.6% within +-25 years
#   0 claims on a ruler with no other type (39), on city coins (150) and on the real out-of-catalog coin.
# The portrait photo = the one whose nearest catalog rows are mostly OBVERSE photos (users swap the two; right
# side 97%). Voting with the photo that has the stronger ruler vote instead was measured too: <= 84% precision
# (late-Roman reverses are generic and crowd the vote) - not used.
# The table (ruler from the authority field or the obverse description) is built from the catalog:
# scripts/ai_eval/hukumdar_tablosu.py + hiyerarsi_uret.py. Missing file -> the layer is simply off.
HIER_PATH = "/app/index/hiyerarsi.json"
NOTES_PATH = "/app/index/hukumdar_notlari.json"   # optional {name: {name_tr, name_en, kind, reign_tr, reign_en, tr, en} |
                                                  #           "dynasty:<id>": {tr, en}}
# ---- ADR-012 (2026-11): shortlist comparison ----
# Each returned candidate gets `distinguish`: the fields that tell it apart from the other returned candidates (mint
# mark, field marks, legend from ANS open data; catalog description words), and a group number for candidates our data
# cannot separate. Data: NumisTR scripts/ai1/ayirt_veri.py -> AYIRT_PATH, loaded at start and reloaded on the next
# request after the file changes (replace it with an atomic mv; no restart). The layer answers only while AYIRT_FLAG
# exists (checked per request: delete = off, no restart). It never fails a recognition.
AYIRT_PATH = "/app/index/ayirt_veri.json"
# ---- Kapsam (2026-11-25, PRO/AI değerlendirmesi A): weak unverified candidates -> "outside the catalog" ----
# Real phone photos (123 coins from a Facebook group, 65% struck outside today's Türkiye) showed that an UNVERIFIED top
# candidate below SCOPE_MAX is mostly a wrong coin. Exact ties count too. Alexander / Philip III types (titles "Price
# ...") are exempt: a huge family of near-identical types whose confidence stays low even when the type is right.
# Measured (2026-11-25): Facebook set 15 of 19 wrong candidate lists hidden, 0 of 7 right ones; VCoins seller photos
# (124 catalog coins, top-1 right 52) 3 right top-1 answers hidden. The response then says
# no_match_reason='out_of_catalog' with no candidates; the identification card (ruler / dynasty / date) is kept.
# Checked per request while SCOPE_FLAG exists (delete = off).
# Report: NumisTR claudedocs/ai-gercek-fb-seti-degerlendirme-2026-11-25.md
SCOPE_FLAG = "/app/index/kapsam.on"
# ---- C3 (2026-12-03): the scope rule no longer withholds the candidates ----
# Roman provincial seller photos (71 coins whose type IS in the catalog): the scope rule answered 'out_of_catalog' for 32
# of them (45%); the right type was the first candidate for 16 and among the first five for 26. CN types sit in the index
# with a single museum specimen, so the confidence stays below SCOPE_MAX even when the type is right (four other
# families: 7 of 326 withheld). While SCOPE_NEAR_FLAG exists an 'out_of_catalog' answer keeps the reason and an empty
# `matches`, but carries the closest candidates in `near_matches` exactly like a below-confidence answer (NEAR_N,
# NEAR_MIN_CONF); the app lists them under "no certain match - closest candidates". Checked per request (delete = off,
# no restart). Report: NumisTR claudedocs/ai-r2-roma-basvuru-dizini-2026-12-02.md "Ek ölçüm E · SONUÇ"
SCOPE_NEAR_FLAG = "/app/index/kapsam_aday.on"
# ---- Roma başvuru (2026-12-03): Roman imperial coins of the Rome mint are not in the catalogue ----
# A separate reference set (OCRE types of the Rome mint with open-licence museum photos: 9,290 types, ~64,000 photo
# vectors, ft3 space) is searched with the same photos. While ROMA_FLAG exists, for an UNVERIFIED answer:
#  - K: when the best reference type scores at least as well as the best catalogue candidate (cosine difference >=
#    ROMA_K) the answer is 'out_of_catalog' (the catalogue candidates still travel in near_matches, C3);
#  - when K holds and the reference itself is a plausible match (confidence >= MIN_CONF) the response carries the
#    nearest reference types (`reference_matches`) and the identification card names the portrait from them:
#    one name only if ROMA_VOTE_SOLO of the first ROMA_VOTE_N reference types agree, or if the card's own name is the
#    majority with ROMA_VOTE_CARD votes; otherwise up to ROMA_ALT_N "possible rulers". The card's own name is never
#    used alone for such a coin (seller photos of 533 Rome-mint coins: card alone 50 of 70 right; this rule 95 of 96).
# Gods, personifications and anonymous "portraits" are never offered as a name (left out of the data file).
# Data: NumisTR scripts/ai1/roma_basvuru_kur.py -> ROMA_VEC + ROMA_META (loaded on first use). Optional layer: it
# never fails a recognition. Report: NumisTR claudedocs/ai-roma-basvuru-sunucu-2026-12-03.md
ROMA_FLAG = "/app/index/roma_basvuru.on"
ROMA_VEC = "/app/index/roma_basvuru_ft3.npz"
ROMA_META = "/app/index/roma_basvuru.json"
ROMA_K = -0.022                 # reference top - catalogue top, cosine (measured as -0.02 on the ft1 scale, x 1.106)
ROMA_VOTE_N, ROMA_VOTE_SOLO, ROMA_VOTE_CARD = 10, 8, 5
ROMA_ALT_N = 3
ROMA_LIST_N = 5
# ---- Lejant + portre (2026-11-25): ruler card for unverified coins from the legend + a portrait head ----
# The portrait side's coin crop is unwrapped along the rim and read with PP-OCRv5 (no text detection); a ruler word
# (ANTONINVS, GETA, CONSTANTINVS ...) gives candidate persons and a linear portrait head (trained on the catalog's
# obverse vectors, labels = person in the portrait) picks among them. Only when nothing is verified and the portrait
# vote named no ruler (or a strong legend names another person). Measured offline on real photos (right / named):
# Facebook 17/17, VCoins 8/9, Facebook group set 23/24 (images not used for tuning: 5/5 after the NERO +
# DRVSVS rule; 5/6 before). Checked per request while LEJANT_FLAG exists (delete = off).
LEJANT_FLAG = "/app/index/lejant.on"
LEJANT_BAS = "/app/index/hukumdar_bas_ft3.npz"
LEJANT_MODEL = "/app/models/ocr/en_PP-OCRv5_mobile_rec"
LEJANT_THREADS = 2
# Warm-up (2026-12-08): the OCR model (paddleocr import + oneDNN set-up + first inference) used to load inside the first
# unverified request after a restart. Measured on the live VPS that day: 8.4 s after one restart, 176 s after the next
# (the request waited, the smoke client's 120 s limit cut it). A background thread now loads the reader and reads one
# synthetic crop right after start-up; /health and requests that never reach the legend layer do not wait for it.
# Runs only while LEJANT_FLAG exists. Checked before going live (throwaway container, same image): loading paddleocr in
# a non-main thread works, and its readings differ from a main-thread load only as much as two main-thread runs do.
LEJANT_ISIT_KIRPIM = 512        # synthetic crop edge (px): a fallback circle -> the same strip / window shapes as a coin
LEJANT_ISIT_BEKLE = 300         # a request that needs the reader while the warm-up still runs waits at most this (s):
                                # requests run one at a time on the event loop, so the OCR predictor has never been
                                # called from two threads at once; the request waits instead (no longer than the old
                                # first-use load). After the limit the layer is skipped for that request.
# Second portrait head (2026-11-26, update 5): trained on the catalog obverse vectors + licensed Wikimedia Commons coin
# photos with the person in the portrait as label (NumisTR scripts/ai1/hukumdar_commons.py). Optional file: missing ->
# one head as before. Used two ways:
#  - legend: when the catalog head rejects the legend's person (portrait rank > 5), the second head is asked
#  - portrait gate (while PORTRE_KAPI_FLAG exists, checked per request): an unverified portrait-vote ruler is kept only
#    when the second head ranks the same person first.
# Measured on real phone photos (Facebook groups, 2,292 pieces; never used for training or tuning), checked by eye:
# legend +24 right names (Caracalla ANTONINVS denarii, Gordian III, Hadrian), +1 wrong (Caracalla -> Antoninus Pius);
# portrait-only names 5 right / 9 wrong -> 5 right / 4 wrong (GALLIENVS AVG coins named Claudius II, VESPASIANVS named
# Constantine I) and 2 names from reverse photos dropped. Earlier Facebook set 15/15 -> 17/17; VCoins 20/21 -> 19/20
# (one right portrait-only Augustus dropped). Report: runbook 2026-11-25-ai-lejant-portre.md section 9.
# Gate head (2026-11-26, update 6): the second head was retrained on 3,354 Commons photos (was 881). It picks Caracalla
# better in the legend, but as the gate it dropped right late-Roman portrait names (Constantius II, Licinius, Galerius,
# Numerian), so the gate keeps the 881-photo head in its own optional file (missing -> the gate uses the second head).
# Same phone set: names agreeing with the caption 108 -> 112, disagreeing 4 -> 3; earlier Facebook set 17/0 -> 18/1;
# VCoins unchanged 19/1. Report: runbook 2026-11-25-ai-lejant-portre.md section 10.
LEJANT_BAS2 = "/app/index/hukumdar_bas_commons_ft3.npz"
LEJANT_KAPI_BAS = "/app/index/hukumdar_bas_kapi_ft3.npz"
PORTRE_KAPI_FLAG = "/app/index/portre_kapi.on"
SCOPE_MAX = 0.42
AYIRT_FLAG = "/app/index/ayirt.on"
# Faz 0 A1 (2026-12-01): ruler filter. On an unverified answer, the ruler the legend layer named (lejant_okur.karar)
# moves the candidates of that ruler (hierarchy `a` = portrait person or `o` = authority) among the first SUZGEC_K
# visual candidates ahead of the others; visual order is kept inside both groups. Only the ORDER of the shown list
# changes: acceptance, scope and the reason were already decided from the visual evidence. Offline (Mac, D0 scoring,
# live index copy; VCoins 124 + FB 123): VCoins top-1 49 -> 51 with no loss, FB top candidate's ruler right 7 -> 17 / 65.
# Plan: NumisTR claudedocs/ai-veri-kolu-faz0-plan-2026-12-01.md "Ölçüm A1". Checked per request; off = old behaviour.
SUZGEC_FLAG = os.environ.get("NUMISTR_SUZGEC_FLAG", "/app/index/hukumdar_suzgec.on")
SUZGEC_K = 20
HIER_T = 0.0553                 # ft1: 0.05
BASIS_K = 20                    # rows looked at to tell which photo is the portrait (obverse) side
RULER_K, RULER_SHARE, RULER_MIN_COS = 10, 0.70, 0.625     # ft1: 0.60
DYN_K, DYN_SHARE, DYN_MIN_COS = 30, 0.70, 0.514       # obverse rows only (ft1: 0.50)
MINT_K, MINT_SHARE, MINT_MIN_COS = 10, 0.80, 0.569    # obverse rows only (ft1: 0.55)
DATE_K, DATE_MAX_SPAN = 20, 100
DATE_MIN_COS = 0.514            # (ft1: 0.50) catalog-like photos are 88-90% right even below this, but the one real
                                # out-of-catalog coin (cos 0.45-0.48) got a date ~300 years off -> cautious floor
REV_N = 3                       # ruler's types closest to the other face (stage 2)

# ---- Faz B: optional collector-provided attributes (metal / weight / diameter) ----
# Small cosine bonus/penalty so attributes re-rank near-ties without overpowering vision.
_S = EMB_SCALE if PROJ_PATH else 1.0          # Faz E: bonuses are in cosine units -> rescale
ATTR_METAL_BONUS, ATTR_METAL_PENALTY = 0.010 * _S, -0.015 * _S
ATTR_W_TOL, ATTR_W_FAR = 0.12, 0.30          # relative weight tolerance / far bound
ATTR_W_BONUS, ATTR_W_PENALTY = 0.010 * _S, -0.012 * _S
ATTR_D_TOL, ATTR_D_FAR = 0.08, 0.25          # relative diameter tolerance / far bound
ATTR_D_BONUS, ATTR_D_PENALTY = 0.008 * _S, -0.010 * _S
METAL_ALIASES = {
    'gumus': 'silver', 'gümüş': 'silver', 'ag': 'silver', 'ar': 'silver', 'silver': 'silver',
    'bronz': 'copper', 'bronze': 'copper', 'ae': 'copper', 'bakir': 'copper', 'bakır': 'copper', 'copper': 'copper',
    'altin': 'gold', 'altın': 'gold', 'au': 'gold', 'av': 'gold', 'gold': 'gold',
    'elektron': 'electrum', 'electrum': 'electrum', 'el': 'electrum',
    'kursun': 'lead', 'kurşun': 'lead', 'lead': 'lead', 'pb': 'lead',
    'billon': 'billon', 'potin': 'potin', 'orichalcum': 'orichalcum', 'orikalkum': 'orichalcum',
}


def _conf(d: float) -> float:
    return float(np.clip((float(d) - DIST_LO) / (DIST_HI - DIST_LO), 0.0, 1.0))


def lf_save(path: str, feats) -> None:
    """Faz D2 cache file: p = N x 2 float32 keypoints, d = N x 128 uint8 descriptors. `feats` None
    (too few keypoints) is stored with N = 0 so that photo is not retried per request. Written to a
    temporary name and renamed, so a reader never sees a partial file."""
    p, d = feats if feats is not None else (np.zeros((0, 2), np.float32), np.zeros((0, 128), np.float32))
    tmp = path + '.tmp'
    with open(tmp, 'wb') as f:
        np.savez_compressed(f, p=np.asarray(p, np.float32), d=np.asarray(d).astype(np.uint8))
    os.replace(tmp, path)


def lf_load(path: str):
    """-> (points, float32 descriptors) exactly as _lf_feats returned them, or None."""
    with np.load(path) as z:
        p, d = z['p'], z['d']
    return (p, d.astype(np.float32)) if len(p) >= 8 else None


class RomaReference:
    """Reference types outside the catalogue (see ROMA_FLAG). Scores follow `_fuse`: per face the best photo of a type,
    0.45 obverse + 0.55 reverse, photos taken the other way round allowed; one photo -> best photo of either face."""

    def __init__(self, vec_path: str, meta_path: str):
        d = np.load(vec_path)
        self.E = d['E'].astype(np.float32)
        self.bas = {'on': d['on_bas'], 'arka': d['arka_bas']}
        self.ix = {'on': d['on_ix'], 'arka': d['arka_ix']}
        with open(meta_path, encoding='utf-8') as f:
            j = json.load(f)
        self.types = j['tipler']
        self.people = j['kisi']
        self.url = j.get('url') or ''
        self.by_note = {v['not']: k for k, v in self.people.items() if v.get('not')}
        assert len(self.types) == len(self.bas['on']) == len(self.bas['arka'])

    def score(self, obv_embs, rev_embs) -> np.ndarray:
        s = {}
        for key, embs in (('on', obv_embs), ('arka', rev_embs)):
            if embs:
                s[key] = (np.stack(embs).astype(np.float32) @ self.E.T).max(0)

        def m(q, t):
            return np.maximum.reduceat(s[q][self.ix[t]], self.bas[t])

        if len(s) == 2:
            return np.maximum(W_OBV * m('on', 'on') + W_REV * m('arka', 'arka'),
                              W_OBV * m('arka', 'on') + W_REV * m('on', 'arka'))
        q = next(iter(s))
        return np.maximum(m(q, 'on'), m(q, 'arka'))


class RecognitionService:
    def __init__(self, efficientnet_path: str = None, faiss_index_path: str = None,
                 faiss_metadata_path: str = None, db_host: str = None, db_port: int = None,
                 db_name: str = None, db_user: str = None, db_password: str = None, **kw):
        self.encoder = None
        self.faiss_index = None
        self.metadata = None
        self.sam = None
        self.art = []
        self.face = []
        self.by_art = {}
        self.rows_by_face = {}
        self._tl = threading.local()
        self._pool = ThreadPoolExecutor(VERIFY_WORKERS) if VERIFY_ENABLED else None
        self.proj = None
        try:
            torch.set_num_threads(4)
            import timm
            logger.info("Loading DINOv3-base backbone...")
            self.encoder = timm.create_model(
                "vit_base_patch16_dinov3", pretrained=True, num_classes=0,
                dynamic_img_size=True).eval()
            if ENCODER_CKPT:
                sd = torch.load(ENCODER_CKPT, map_location="cpu")
                # strict: a mismatched checkpoint must fail loudly, never fall back to stock weights
                self.encoder.load_state_dict(sd.get("encoder", sd), strict=True)
                logger.info("Faz E: fine-tuned encoder %s (epoch %s)" % (ENCODER_CKPT, sd.get("epoch")))
            for p in self.encoder.parameters():
                p.requires_grad = False
            if PROJ_PATH:
                self.proj = np.load(PROJ_PATH).astype(np.float32)
                logger.info("Faz E: projection %s %s" % (PROJ_PATH, self.proj.shape))
            logger.info("Loading SAM2 segmenter...")
            from ultralytics import SAM
            self.sam = SAM("sam2_t.pt")
            logger.info("Loading DINOv3 FAISS index...")
            self.faiss_index = faiss.read_index(INDEX_PATH)
            self.metadata = json.load(open(META_PATH))
            self.art = [m["article_id"] for m in self.metadata]
            self.face = [str(m.get("image_type") or "") for m in self.metadata]
            for i, (a, f) in enumerate(zip(self.art, self.face)):
                self.rows_by_face.setdefault((a, f), []).append(i)
                self.rows_by_face.setdefault((a, '*'), []).append(i)
            self.attrs = {}
            for m in self.metadata:
                a = m["article_id"]
                if a not in self.by_art:
                    self.by_art[a] = m
                at = self.attrs.setdefault(a, {'mat': None, 'w': [], 'd': []})
                if m.get('material'):
                    raw = str(m['material']).strip().lower()
                    at['mat'] = METAL_ALIASES.get(raw, raw)
                for src, dst in (('weight', 'w'), ('diameter', 'd')):
                    try:
                        v = float(str(m.get(src, '')).replace(',', '.'))
                        if v > 0:
                            at[dst].append(v)
                    except Exception:
                        pass
            logger.info("✓ DINOv3+SAM2 loaded (fazA): %d vectors, %d articles"
                        % (self.faiss_index.ntotal, len(self.by_art)))
            if VERIFY_ENABLED and not os.path.isdir(IMG_DIR):
                logger.warning("Faz D: %s missing -> verification skipped, Faz C confidence kept" % IMG_DIR)
        except Exception as e:
            logger.error("DINOv3+SAM2 load failed: %s" % e, exc_info=True)
            self.encoder = None
            self.faiss_index = None
        self.hier, self.dynasties, self.notes, self.by_ruler = {}, {}, {}, {}
        try:
            if os.path.exists(HIER_PATH):
                h = json.load(open(HIER_PATH, encoding="utf-8"))
                self.hier = {int(k): v for k, v in h["makale"].items()}
                self.dynasties = h.get("hanedan", {})
                for a in self.by_art:
                    r = self.hier.get(a, {}).get("a")
                    if r:
                        self.by_ruler.setdefault(r, []).append(a)
            if os.path.exists(NOTES_PATH):
                self.notes = json.load(open(NOTES_PATH, encoding="utf-8"))
            logger.info("Hedef 2: hierarchy %d articles, %d rulers in index, %d notes"
                        % (len(self.hier), len(self.by_ruler), len(self.notes)))
        except Exception as e:                      # the layer is optional: recognition must not depend on it
            logger.error("Hedef 2: hierarchy load failed: %s" % e, exc_info=True)
            self.hier, self.dynasties, self.notes, self.by_ruler = {}, {}, {}, {}
        self.ayirt, self.ayirt_mtime = None, None   # ADR-012
        self.lejant, self.lejant_hata = None, False  # Lejant + portre: loaded on first use while the flag exists
        self._lejant_kilit = threading.Lock()       # warm-up thread and a request must not build two readers
        self._lejant_isit_bitti = threading.Event()  # set when the warm-up has finished (or did nothing)
        self._ayirt_load()
        threading.Thread(target=self._lejant_isit, name="lejant-isit", daemon=True).start()

    def _roma_load(self):
        """Reference set, loaded on the first request that needs it (ROMA_FLAG). None if the files are missing."""
        if getattr(self, '_roma', None) is None and not getattr(self, '_roma_failed', False):
            try:
                if os.path.exists(ROMA_VEC) and os.path.exists(ROMA_META):
                    self._roma = RomaReference(ROMA_VEC, ROMA_META)
                    logger.info("roma: reference loaded: %d types, %d vectors, %d people" % (
                        len(self._roma.types), len(self._roma.E), len(self._roma.people)))
                else:
                    self._roma_failed = True
                    logger.error("roma: reference files missing, layer off")
            except Exception as e:
                self._roma_failed = True
                logger.error("roma: reference not loaded, layer off: %s" % e, exc_info=True)
        return getattr(self, '_roma', None)

    def _roma_person(self, ref, pid):
        """Card entry of a reference person: the catalogue's own note when it has one (same name on every card)."""
        v = ref.people[pid]
        if v.get('not') and v['not'] in self.notes:
            return self._ruler_info(v['not'])
        return {'name': v['en'], 'name_tr': v['tr'], 'name_en': v['en'], 'kind': v.get('tur', 'ruler'), 'share': None,
                'reign_tr': v.get('donem_tr'), 'reign_en': v.get('donem_en'), 'note_tr': None, 'note_en': None}

    def _roma_card(self, ident, ref, p):
        """-> (identification, reference_matches) for an out-of-catalogue answer the reference fits (see ROMA_FLAG)."""
        order = np.argsort(-p)[:20]
        people = [[k for k in ref.types[int(i)]['k'] if k in ref.people] for i in order]
        votes: Dict[str, int] = {}
        for ks in people[:ROMA_VOTE_N]:
            for k in sorted(ks):
                votes[k] = votes.get(k, 0) + 1
        top, n = None, 0
        for k, v in votes.items():                      # first seen wins a tie (the rule as it was measured)
            if v > n:
                top, n = k, v
        card = ref.by_note.get(((ident or {}).get('ruler') or {}).get('name'))
        solo = top if top and (n >= ROMA_VOTE_SOLO or (card == top and n >= ROMA_VOTE_CARD)) else None
        alts = []
        for ks in people:
            for k in sorted(ks):
                if k not in alts:
                    alts.append(k)
        alts = [] if solo else alts[:ROMA_ALT_N]
        shown = [solo] if solo else alts
        dyn = None
        gs = [ref.people[k].get('g') for k in shown if ref.people[k].get('g') in self.dynasties]
        if gs:
            g = max(set(gs), key=lambda x: (gs.count(x), -gs.index(x)))
            if solo or gs.count(g) >= 2 or len(shown) == 1:
                dyn = self._dynasty_info(g)
                # 2026-12-06: the dynasty line is shown only when it agrees with the first listed type. A majority among
                # the "possible rulers" could name another dynasty than the top type (card "Nerva-Antonine" over a list
                # led by Septimius Severus). On 519 Rome-mint coins the two disagreed in 45 and the top type was right in
                # 32 of them; with this rule: right 442, wrong 8, no dynasty line 69 (before 453 / 42 / 24). User
                # decision 6 Dec 2026; measurement NumisTR scripts/ai1/dogrulama/roma_donem_olc.py.
                first = {ref.people[k].get('g') for k in (people[0] if people else []) if ref.people[k].get('g')}
                if first and g not in first:
                    dyn = None
        # date: the reference types of the people shown, among the first ROMA_VOTE_N
        years = [(t.get('s'), t.get('e')) for i, ks in zip(order[:ROMA_VOTE_N], people[:ROMA_VOTE_N])
                 for t in [ref.types[int(i)]] if set(ks) & set(shown) and t.get('s') is not None]
        date = None
        if years:
            lo = min(y[0] for y in years)
            hi = max((y[1] if y[1] is not None else y[0]) for y in years)
            date = {'estimate': None, 'from': int(lo), 'to': int(hi)}
        infos = [self._roma_person(ref, k) for k in alts]
        new = None
        if solo or alts or date:
            new = {'level': 'ruler' if solo else 'dynasty' if dyn else 'date' if date else 'ruler',
                   'basis': (ident or {}).get('basis'),
                   'ruler': self._roma_person(ref, solo) if solo else None,
                   'ruler_alternatives': [x['name'] for x in infos],
                   'ruler_alternatives_tr': [x['name_tr'] for x in infos],
                   'ruler_alternatives_en': [x['name_en'] for x in infos],
                   'dynasty': dyn, 'mint': None, 'date': date, 'reverse': None, 'source': 'reference'}
        refs = []
        for i in order[:ROMA_LIST_N]:
            c = min(_conf(float(p[int(i)])), UNVERIFIED_CAP)
            if c < NEAR_MIN_CONF:
                break
            t = ref.types[int(i)]
            names = [self._roma_person(ref, k) for k in t['k'] if k in ref.people]
            refs.append({'ref': t['id'], 'title': t['ad'], 'authority': t.get('o'), 'denomination': t.get('b'),
                         'material': t.get('m'), 'date_from': t.get('s'), 'date_to': t.get('e'),
                         'portrait_tr': [x['name_tr'] for x in names], 'portrait_en': [x['name_en'] for x in names],
                         'confidence': round(float(c), 4), 'url': ref.url + t['id'], 'rank': len(refs) + 1})
        logger.info("roma: vote=%s %d/%d card=%s solo=%s alts=%s refs=%d" % (top, n, ROMA_VOTE_N, card, solo, alts, len(refs)))
        return (new if new is not None else ident), refs

    def _ayirt_load(self):
        """ADR-012 data: (re)load when the file is new or its mtime changed. A broken file keeps the previous data and is
        not retried until the file changes again (atomic mv gives a new mtime). Optional layer: never raises."""
        m = None
        try:
            if Distinguisher is None or not os.path.exists(AYIRT_PATH):
                return
            m = os.path.getmtime(AYIRT_PATH)
            if m == self.ayirt_mtime:
                return
            d = Distinguisher(AYIRT_PATH)
            self.ayirt, self.ayirt_mtime = d, m
            logger.info("ADR-012: distinguish data v%s (%s), %d types" % (d.version, d.created, len(d.types)))
        except Exception as e:
            self.ayirt_mtime = m
            logger.error("ADR-012: distinguish load failed (previous data kept): %s" % e, exc_info=True)

    # ---- pipeline ----
    def _to_bgr(self, b: bytes):
        return cv2.imdecode(np.frombuffer(b, np.uint8), cv2.IMREAD_COLOR)

    def _segment(self, bgr) -> Tuple[np.ndarray, bool]:
        """Returns (crop, coin_detected). Fallback: center crop, detected=False."""
        h, w = bgr.shape[:2]
        try:
            r = self.sam(bgr, points=[[w // 2, h // 2]], labels=[1], verbose=False)
            m = r[0].masks
            if m is None:
                raise ValueError("no mask")
            a = m.data[0].cpu().numpy().astype(np.uint8)
            if a.sum() < 0.004 * h * w:
                raise ValueError("mask too small")
            ys, xs = np.where(a > 0)
            x0, y0, x1, y1 = xs.min(), ys.min(), xs.max(), ys.max()
            out = bgr.copy()
            out[a == 0] = (235, 235, 235)
            p = int(0.06 * max(x1 - x0, y1 - y0))
            x0, y0 = max(0, x0 - p), max(0, y0 - p)
            x1, y1 = min(w, x1 + p), min(h, y1 + p)
            return out[y0:y1, x0:x1], True
        except Exception:
            s = min(h, w) // 2
            return bgr[max(0, h // 2 - s):h // 2 + s, max(0, w // 2 - s):w // 2 + s], False

    def _sharpness(self, crop) -> float:
        """Detail proxy on the 224px working size (heavy patina/wear -> low)."""
        g = cv2.cvtColor(cv2.resize(crop, (224, 224)), cv2.COLOR_BGR2GRAY)
        return float(cv2.Laplacian(g, cv2.CV_64F).var())

    def _embed(self, bgr):
        rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
        im = cv2.resize(rgb, (224, 224)).astype(np.float32) / 255.0
        x = torch.from_numpy(np.transpose((im - IMN) / IST, (2, 0, 1))[None].astype(np.float32))
        with torch.no_grad():
            f = self.encoder(x).numpy().ravel()
        f = f / (np.linalg.norm(f) + 1e-9)
        if self.proj is not None:                 # Faz E: coin-tuned space (index holds E·W too)
            f = f @ self.proj
            f = f / (np.linalg.norm(f) + 1e-9)
        return f.astype(np.float32)

    def _side(self, image_bytes: bytes):
        """bytes -> {'embs': [raw, seg?], 'detected', 'sharpness'} or None.

        The index was built from RAW (unsegmented) catalog images, while queries
        used to be segmented only — a build/serve mismatch that broke self-match
        on images where SAM grabs a tiny region (mask 1-3%% of frame). Fix: embed
        BOTH the raw frame and the segmented crop and let the best one win per
        article. Raw wins on catalog-style photos; the segmented crop helps on
        real phone photos with backgrounds. Tiny masks (<5%%) are discarded.
        """
        bgr = self._to_bgr(image_bytes)
        if bgr is None:
            return None
        embs = [self._embed(bgr)]
        crop, detected = self._segment(bgr)
        h, w = bgr.shape[:2]
        if detected:
            ch, cw = crop.shape[:2]
            if (ch * cw) < 0.05 * h * w:      # SAM latched onto a tiny region
                detected = False
            else:
                embs.append(self._embed(crop))
        center = None
        if not detected:
            # No coin mask: the centre square is searched and verified too. A gallery photo is sent uncropped
            # (the app's camera crops to its guide circle, the gallery does not): on a photo of a screen the raw
            # frame is mostly browser chrome and ranked nothing above MIN_CONF -> "no coin detected"
            # (real screen photos 2026-10-09: 4 of 77). The coin is almost always in the centre square.
            s = min(h, w) // 2
            center = bgr[max(0, h // 2 - s):h // 2 + s, max(0, w // 2 - s):w // 2 + s]
            if center.shape[0] * center.shape[1] < 0.9 * h * w:     # a square frame is already "the centre"
                embs.append(self._embed(center))
            else:
                center = None
        return {
            'embs': embs,
            'detected': detected,
            'sharpness': round(self._sharpness(crop if detected else bgr), 1),
            'vimg': crop if detected else (center if center is not None else bgr),  # Faz D: local features
            'vraw': bgr if (detected or center is not None) else None,      # ... and of the whole frame (_verify)
        }

    def _search_side(self, embs, exclude=frozenset()) -> Dict[int, float]:
        """Search with every embedding variant of one side -> best cosine per article.
        `exclude`: index rows to ignore (evaluation: held-out query photos)."""
        best: Dict[int, float] = {}
        for emb in embs:
            D, I = self.faiss_index.search(emb.reshape(1, -1).astype(np.float32), SEARCH_K)
            for d, i in zip(D[0], I[0]):
                if i < 0 or int(i) in exclude:
                    continue
                a = self.art[i]
                if a not in best or d > best[a]:
                    best[a] = float(d)
        return best

    def _face_score(self, embs, a, face, exclude, cache) -> Optional[float]:
        """Exact best cosine between a query side and article `a`'s vectors of `face`
        ('on' / 'arka'); falls back to all of the article's vectors if it has none of
        that face. None if the article has no usable vector."""
        rows = self.rows_by_face.get((a, face)) or self.rows_by_face.get((a, '*')) or []
        best = None
        for r in rows:
            if r in exclude:
                continue
            v = cache.get(r)
            if v is None:
                v = self.faiss_index.reconstruct(int(r))
                cache[r] = v
            for e in embs:
                d = float(np.dot(e, v))
                if best is None or d > best:
                    best = d
        return best

    def _fuse(self, obv, rev, exclude=frozenset(), mode=None, with_swap=False):
        """-> (fused {article: score}, obv_scores {article: cos}, rev_scores {article: cos})
        [+ set of articles whose photos matched the other way round, when `with_swap`]."""
        mode = mode or FUSION_MODE
        obv_best = self._search_side(obv['embs'], exclude) if obv else {}
        rev_best = self._search_side(rev['embs'], exclude) if rev else {}
        fused: Dict[int, float] = {}
        if not (obv and rev) or mode == 'legacy':
            # single side, or Faz A: weighted when both sides hit, single side as-is
            for a in set(obv_best) | set(rev_best):
                do, dr = obv_best.get(a), rev_best.get(a)
                if do is not None and dr is not None:
                    fused[a] = W_OBV * do + W_REV * dr
                else:
                    fused[a] = do if do is not None else dr
            return (fused, obv_best, rev_best, set()) if with_swap else (fused, obv_best, rev_best)

        # Faz C: score every candidate on both sides against its own vectors
        cache: Dict[int, np.ndarray] = {}
        o_sc: Dict[int, float] = {}
        r_sc: Dict[int, float] = {}
        swapped = set()
        for a in set(obv_best) | set(rev_best):
            o_on = self._face_score(obv['embs'], a, 'on', exclude, cache)
            r_ar = self._face_score(rev['embs'], a, 'arka', exclude, cache)
            if o_on is None or r_ar is None:
                continue
            normal = W_OBV * o_on + W_REV * r_ar
            # photos taken the other way round: "obverse" photo shows the reverse
            o_ar = self._face_score(obv['embs'], a, 'arka', exclude, cache)
            r_on = self._face_score(rev['embs'], a, 'on', exclude, cache)
            swap_score = W_OBV * r_on + W_REV * o_ar
            if swap_score > normal:
                fused[a], o_sc[a], r_sc[a] = swap_score, o_ar, r_on
                swapped.add(a)
            else:
                fused[a], o_sc[a], r_sc[a] = normal, o_on, r_ar
        return (fused, o_sc, r_sc, swapped) if with_swap else (fused, o_sc, r_sc)

    # ---- Faz D: local-feature verification ----
    def _lf(self):
        """Per-thread OpenCV objects: SIFT/CLAHE/FLANN are not thread-safe (segfault, measured)."""
        t = self._tl
        if not hasattr(t, 'sift'):
            t.sift = cv2.SIFT_create(nfeatures=VERIFY_FEATURES)
            t.clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))
            t.flann = cv2.FlannBasedMatcher(dict(algorithm=1, trees=4), dict(checks=32))
        return t

    def _lf_feats(self, bgr):
        """-> (N x 2 points, N x 128 descriptors) or None. No cv2.KeyPoint objects are kept."""
        if bgr is None:
            return None
        t = self._lf()
        g = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
        s = VERIFY_SIZE / max(g.shape[:2])
        g = t.clahe.apply(cv2.resize(g, (max(1, int(g.shape[1] * s)), max(1, int(g.shape[0] * s))),
                                     interpolation=cv2.INTER_AREA))
        kp, des = t.sift.detectAndCompute(g, None)
        if des is None or len(kp) < 8:
            return None
        return np.float32([k.pt for k in kp]), des.astype(np.float32)

    def _lf_inliers(self, fq, fc) -> int:
        if fq is None or fc is None:
            return 0
        (pq, dq), (pc, dc) = fq, fc
        pairs = self._lf().flann.knnMatch(dq, dc, k=2)
        good = [m for m, n in (p for p in pairs if len(p) == 2) if m.distance < VERIFY_RATIO * n.distance]
        if len(good) < 6:
            return 0
        _, mask = cv2.estimateAffinePartial2D(pq[[g.queryIdx for g in good]], pc[[g.trainIdx for g in good]],
                                              method=cv2.RANSAC, ransacReprojThreshold=VERIFY_RANSAC_PX)
        return int(mask.sum()) if mask is not None else 0

    def _lf_catalog(self, name: str):
        """-> (catalog photo features or None, source): 'lf' precomputed (Faz D2), 'img' computed from
        the photo, None photo unavailable."""
        if LF_DIR:
            try:
                return lf_load(os.path.join(LF_DIR, name + '.npz')), 'lf'
            except FileNotFoundError:
                pass
            except Exception as e:                  # a damaged file must not fail the request
                logger.warning("Faz D2: unreadable features for %s: %s" % (name, e))
        img = cv2.imread(os.path.join(IMG_DIR, name), cv2.IMREAD_COLOR)
        if img is None:
            return None, None
        return self._lf_feats(img), 'img'

    def _row_inliers(self, job) -> Tuple[int, Optional[str]]:
        """(index row, query feature sets) -> (best inliers, feature source); -1 if the photo is unavailable."""
        r, fqs = job
        name = os.path.basename(str(self.metadata[r].get('image_path') or ''))
        fc, src = self._lf_catalog(name) if name else (None, None)
        if src is None:
            return -1, None
        return max(self._lf_inliers(fq, fc) for fq in fqs), src

    def _side_lf(self, s, key):
        """SIFT features of a side's 'vimg' / 'vraw', computed once per request (AI11 check and _verify)."""
        c = s.setdefault('lf', {})
        if key not in c:
            c[key] = self._lf_feats(s.get(key))
        return c[key]

    def _same_face(self, obv, rev, exclude=frozenset()) -> Optional[int]:
        """AI11: -> inliers between the two photos when they show the same face of the coin, else None."""
        if self._pool is not None:                  # every verification image at once: _verify reuses them
            list(self._pool.map(lambda j: self._side_lf(*j),
                                [(s, k) for s in (obv, rev) for k in ('vimg', 'vraw') if s.get(k) is not None]))
        inl = self._lf_inliers(self._side_lf(obv, 'vimg'), self._side_lf(rev, 'vimg'))  # coin crops, not frames
        if inl >= SAME_FACE_INLIERS_SURE:
            return inl
        if inl < SAME_FACE_INLIERS:
            return None
        # moderate evidence: both photos must also prefer one face of the obverse photo's leading candidate
        best = self._search_side(obv['embs'], exclude)
        if not best:
            return None
        a = max(best, key=best.get)
        cache: Dict[int, np.ndarray] = {}
        s = [self._face_score(x['embs'], a, face, exclude, cache) for x in (obv, rev) for face in ('on', 'arka')]
        if None in s:
            return None
        go, gr = s[0] - s[1], s[2] - s[3]           # > 0: the photo looks like this article's obverse
        return inl if go * gr > 0 and min(abs(go), abs(gr)) >= SAME_FACE_GAP else None

    def _verify(self, obv, rev, cand_ids, swapped, exclude=frozenset()):
        """Local-feature check of `cand_ids`. -> ({article: (obverse_photo_inliers, reverse_photo_inliers)},
        photos_checked, photos_missing, photos_with_precomputed_features)."""
        sides = (obv, rev)                          # both query crops at once (Faz D2: was one after the other)
        # The SAM crop can be a part of the coin: prompted at the centre it sometimes takes the central device
        # instead of the coin (canary 2026-10-09: 15000 -> a 31% fragment, 56 inliers vs 1000 for the whole
        # frame). The catalog features come from whole frames, so the whole frame is checked too and the
        # better of the two counts. Measured over 400 catalog photos: claudedocs/deploy/runbooks/
        # 2026-10-09-ai-kirpim-dogrulama.md
        imgs = [(k, key) for k, s in enumerate(sides) if s for key in ('vimg', 'vraw') if s.get(key) is not None]
        feats = list(self._pool.map(lambda kk: self._side_lf(sides[kk[0]], kk[1]), imgs))
        fq = [[f for (k2, _), f in zip(imgs, feats) if k2 == k and f is not None] for k in range(2)]
        q = [(s, f) if s else None for s, f in zip(sides, fq)]
        # A single photo says nothing about which face it shows (the app sends it as "obverse"), and the
        # search already matched it against both faces. Verifying it against the obverse photos only left
        # every reverse-only scan unverified, capped at UNVERIFIED_CAP (canary 2026-10-09: image 15000 =
        # reverse of 5517 -> 4 inliers vs its obverse, 782 vs its reverse). The VERIFY_ROWS closest photos
        # of either face are checked instead, so the cost per candidate is unchanged.
        single = (obv is None) != (rev is None)
        plan, jobs = {}, {}
        for a in cand_ids:
            faces = ('*', '*') if single else ('arka', 'on') if a in swapped else ('on', 'arka')
            plan[a] = []
            for k, face in enumerate(faces):
                if q[k] is None or not q[k][1]:
                    plan[a].append([])
                    continue
                rows = [r for r in (self.rows_by_face.get((a, face)) or self.rows_by_face.get((a, '*')) or [])
                        if r not in exclude]
                if len(rows) > VERIFY_ROWS:
                    embs = q[k][0]['embs']
                    sim = {r: max(float(np.dot(e, self.faiss_index.reconstruct(int(r)))) for e in embs)
                           for r in rows}
                    rows = sorted(rows, key=sim.get, reverse=True)[:VERIFY_ROWS]
                plan[a].append(rows)
                for r in rows:
                    jobs[(k, r)] = (r, q[k][1])
        got = dict(zip(jobs, self._pool.map(self._row_inliers, jobs.values()))) if jobs else {}
        res = {j: v for j, (v, _) in got.items()}
        missing = sum(1 for v in res.values() if v < 0)
        precomputed = sum(1 for _, src in got.values() if src == 'lf')
        out = {a: tuple(max([max(0, res[(k, r)]) for r in rows] or [0]) for k, rows in enumerate(p))
               for a, p in plan.items()}
        return out, len(res) - missing, missing, precomputed

    @staticmethod
    def _verified_conf(inl: int) -> float:
        if inl < VERIFIED_MIN:
            return VERIFIED_REL_CONF
        f = (inl - VERIFIED_MIN) / max(1, VERIFIED_INL_HI - VERIFIED_MIN)
        return float(np.clip(VERIFIED_CONF_LO + f * (VERIFIED_CONF_HI - VERIFIED_CONF_LO),
                             VERIFIED_CONF_LO, VERIFIED_CONF_HI))

    def _attr_adjust(self, article_id, metal, weight_g, diameter_mm) -> float:
        """Faz B: cosine adjustment from optional collector attributes. 0 when unknown."""
        at = getattr(self, 'attrs', {}).get(article_id)
        if not at:
            return 0.0
        adj = 0.0
        if metal and at['mat']:
            adj += ATTR_METAL_BONUS if at['mat'] == metal else ATTR_METAL_PENALTY
        for user_v, vals, tol, far, bon, pen in (
            (weight_g, at['w'], ATTR_W_TOL, ATTR_W_FAR, ATTR_W_BONUS, ATTR_W_PENALTY),
            (diameter_mm, at['d'], ATTR_D_TOL, ATTR_D_FAR, ATTR_D_BONUS, ATTR_D_PENALTY),
        ):
            if user_v and vals:
                rel = min(abs(user_v - v) / max(v, 1e-6) for v in vals)
                if rel <= tol:
                    adj += bon
                elif rel >= far:
                    adj += pen
        return adj

    # ---- Hedef 2: ruler / dynasty / mint / date ----
    def _vote(self, cands, key, k):
        """cands [(article, cos)] best first -> [(name, share)] best first. Candidates without the attribute vote
        for nobody: they still count in the total, so a mostly unlabeled neighbourhood never yields a claim."""
        if not cands:
            return []
        c0, oy, tot = cands[0][1], {}, 0.0
        for a, c in cands[:k]:
            w = math.exp((c - c0) / HIER_T)
            tot += w
            v = self.hier.get(a, {}).get(key)
            if v:
                oy[v] = oy.get(v, 0.0) + w
        return sorted(((v, w / tot) for v, w in oy.items()), key=lambda x: -x[1])

    def _lejant_al(self, isit=False):
        """-> LejantOkur or None (flag off, module / head missing, a previous load failed, or the warm-up did not
        finish within LEJANT_ISIT_BEKLE). isit=True only from the warm-up thread (it must not wait for itself)."""
        if LejantOkur is None or self.lejant_hata or not os.path.exists(LEJANT_FLAG):
            return None
        if not isit and not self._lejant_isit_bitti.is_set():
            t0 = time.time()
            if not self._lejant_isit_bitti.wait(LEJANT_ISIT_BEKLE):
                logger.warning("lejant: warm-up still running after %d s, layer skipped for this request"
                               % LEJANT_ISIT_BEKLE)
                return None
            logger.info("lejant: request waited %d ms for the warm-up" % ((time.time() - t0) * 1000))
        if self.lejant is None:
            with self._lejant_kilit:
                if self.lejant is None and not self.lejant_hata:
                    try:
                        if os.path.exists(LEJANT_BAS2):
                            kapi = LEJANT_KAPI_BAS if os.path.exists(LEJANT_KAPI_BAS) else None
                            lo = LejantOkur(LEJANT_MODEL, LEJANT_BAS, threads=LEJANT_THREADS,
                                            bas2_path=LEJANT_BAS2, kapi_path=kapi)
                        else:
                            lo = LejantOkur(LEJANT_MODEL, LEJANT_BAS, threads=LEJANT_THREADS)
                        logger.info("lejant: head loaded (%d classes, second head %s, gate head %s)"
                                    % (len(lo.siniflar), getattr(lo, 'W2', None) is not None,
                                       getattr(lo, 'Wk', None) is not None))
                        self.lejant = lo                # published only when complete
                    except Exception as e:
                        logger.error("lejant: head load failed, layer off: %s" % e)
                        self.lejant_hata = True
        return self.lejant

    def _lejant_isit(self):
        """Background, once at start-up: build the reader and read one synthetic crop, so the first real unverified
        request does not pay for the OCR model load. Any failure only leaves the old behaviour (load on first use)."""
        try:
            lo = self._lejant_al(isit=True)
            if lo is None:
                return
            t0 = time.time()
            crop = np.full((LEJANT_ISIT_KIRPIM, LEJANT_ISIT_KIRPIM, 3), 128, np.uint8)
            n = len(lo.oku(crop))
            logger.info("lejant: warm-up %d ms (%d windows read, OCR model %s)"
                        % ((time.time() - t0) * 1000, n, "ready" if getattr(lo, '_rec', None) is not None else "off"))
        except Exception as e:
            logger.warning("lejant: warm-up failed, first request loads it: %s" % e)
        finally:
            self._lejant_isit_bitti.set()

    def _lejant_ust(self, ident, obv, rev, verified):
        """Unverified result -> ruler from the portrait side's legend + portrait head. When the portrait vote already
        named a ruler, a strong legend (a name word read exactly twice or within tolerance three times) naming another
        person replaces it (the portrait vote is wrong on near-identical late portraits; real photos: Claudius II on a
        Gallienus antoninianus)."""
        if verified or (ident and ident.get('level') == 'type'):
            return ident
        claimed = ((ident.get('ruler') or {}).get('name') if ident and ident.get('level') == 'ruler' else None)
        lo = self._lejant_al()
        if lo is None:
            return ident
        basis = (ident or {}).get('basis') or 'obverse'
        side = (obv if basis == 'obverse' else rev) or obv or rev
        if side is None or not side.get('embs'):
            return ident
        vec = side['embs'][1] if side.get('detected') and len(side['embs']) > 1 else side['embs'][0]
        t0 = time.time()
        # reads kept on the side: AI14's second pass copies the side dict (shallow) and would read the same crop again
        # (live 25 Nov: 2 x 1.3 s per unverified request); the decision is cheap and is redone
        okuma = side.get('lejant_okuma')
        if okuma is None:
            okuma = side['lejant_okuma'] = lo.oku(side.get('vimg'))
        r = lo.karar(okuma, vec)
        side['lejant_karar'] = r                # Faz 0 A1 reads the raw legend decision
        logger.info("lejant: %d ms decision=%s" % ((time.time() - t0) * 1000, r))
        if not r:
            return ident
        if claimed and (r['ruler'] == claimed or not r.get('strong')):
            if r['ruler'] == claimed:
                ident = dict(ident)
                ident['legend'] = {'tokens': r['tokens'], 'portrait_p': r['p'], 'agrees': True}
            return ident
        name, alts = r['ruler'], r['alternatives']
        new = dict(ident) if ident else {'level': None, 'basis': basis, 'ruler': None, 'ruler_alternatives': [],
                                         'ruler_alternatives_tr': [], 'ruler_alternatives_en': [], 'dynasty': None,
                                         'mint': None, 'date': None, 'reverse': None}
        new['level'] = 'ruler'
        new['ruler'] = self._ruler_info(name)
        new['ruler_alternatives'] = alts
        new['ruler_alternatives_tr'] = self._alt_names(alts, 'tr')
        new['ruler_alternatives_en'] = self._alt_names(alts, 'en')
        g = self.hier.get(self.by_ruler.get(name, [None])[0] or -1, {}).get('g')
        if g in self.dynasties:
            new['dynasty'] = self._dynasty_info(g)
        new['legend'] = {'tokens': r['tokens'], 'portrait_p': r['p'], 'replaced': claimed}
        return new

    def _ruler_filter(self, ranked, ruler):
        """Faz 0 A1: -> `ranked` with the candidates of `ruler` among the first SUZGEC_K moved ahead, or None (no
        candidate of that ruler there, or the order would not change)."""
        head = ranked[:SUZGEC_K]
        hit = [(a, d) for a, d in head
               if ruler in (self.hier.get(a, {}).get('a'), self.hier.get(a, {}).get('o'))]
        if not hit:
            return None
        new = hit + [x for x in head if x not in hit]
        if new == head:
            return None
        return new + ranked[SUZGEC_K:]

    def _portre_kapi(self, ruler, side):
        """Portrait-vote ruler (unverified result) -> kept, or None when the second portrait head does not rank the
        same person first. No second head / no legend layer / no vector -> kept (behaviour as before)."""
        lo = self._lejant_al()
        if lo is None or not hasattr(lo, 'kapi') or side is None or not side.get('embs'):
            return ruler
        vec = side['embs'][1] if side.get('detected') and len(side['embs']) > 1 else side['embs'][0]
        if lo.kapi(vec, ruler[0]):
            return ruler
        logger.info("lejant: portrait gate dropped %s" % ruler[0])
        return None

    def _ruler_info(self, name, share=None):
        # name = catalog canonical (English, may carry ", governor of Asia"); the app shows name_tr / name_en.
        # kind (ruler | family | official | community) picks the card title: a governor or a people is no "ruler".
        n = self.notes.get(name) or {}
        return {'name': name, 'name_tr': n.get('name_tr', name), 'name_en': n.get('name_en', name),
                'kind': n.get('kind', 'ruler'), 'share': None if share is None else round(share, 3),
                'reign_tr': n.get('reign_tr'), 'reign_en': n.get('reign_en'), 'note_tr': n.get('tr'), 'note_en': n.get('en')}

    def _alt_names(self, names, lang):
        return [(self.notes.get(x) or {}).get('name_' + lang, x) for x in names]

    def _display_title(self, title, prefixes, canonical, lang):
        # AI10 (3): catalog titles are the same in both languages and start with the English authority field
        # ("T. Ampius, governor of Asia Laodiceia ad Lycum Metcalf 2017 I"); the card shows the display name instead
        # ("T. Ampius Balbus Laodiceia ad Lycum Metcalf 2017 I"). Titles not starting with the authority are kept.
        name = (self.notes.get(canonical) or {}).get('name_' + lang) if canonical else None
        if not name:
            return title
        for p in prefixes:
            if p and title.startswith(p + ' '):
                return name + title[len(p):]
        return title

    def _dynasty_info(self, gid, share=None):
        d = self.dynasties.get(gid) or {}
        n = self.notes.get('dynasty:' + gid) or {}
        return {'id': gid, 'name_tr': d.get('tr', gid), 'name_en': d.get('en', gid),
                'share': None if share is None else round(share, 3), 'note_tr': n.get('tr'), 'note_en': n.get('en')}

    def _date_range(self, cands):
        """Weighted midpoint of the candidates' dates -> {estimate, from, to} (weighted 25-75 percentile)."""
        if not cands:
            return None
        c0, pts = cands[0][1], []
        for a, c in cands[:DATE_K]:
            h = self.hier.get(a, {})
            if h.get('s') is None:
                continue
            pts.append(((h['s'] + (h['e'] if h.get('e') is not None else h['s'])) / 2.0, math.exp((c - c0) / HIER_T)))
        if not pts:
            return None
        pts.sort()
        tw = sum(w for _, w in pts)

        def q(p):
            acc = 0.0
            for x, w in pts:
                acc += w
                if acc >= p * tw:
                    return x
            return pts[-1][0]
        r5 = lambda x: int(5 * round(x / 5.0))  # noqa: E731
        lo, hi = q(0.25), q(0.75)
        if hi - lo > DATE_MAX_SPAN:
            return None
        return {'estimate': r5(sum(x * w for x, w in pts) / tw), 'from': r5(lo), 'to': r5(hi)}

    def _hier_candidates(self, embs, exclude):
        """[(article, cos, face of its closest row)] best first, each article at its closest row."""
        best: Dict[int, Tuple[float, str]] = {}
        for emb in embs:
            D, I = self.faiss_index.search(emb.reshape(1, -1).astype(np.float32), SEARCH_K)
            for d, i in zip(D[0], I[0]):
                if i < 0 or int(i) in exclude:
                    continue
                a = self.art[i]
                if a not in best or d > best[a][0]:
                    best[a] = (float(d), self.face[i])
        c = sorted(best.items(), key=lambda kv: -kv[1][0])
        return [(a, d, f) for a, (d, f) in c[:2 * max(RULER_K, DYN_K, MINT_K, DATE_K)]]

    @staticmethod
    def _obverse_weight(cands) -> float:
        """Share of the top BASIS_K (similarity-weighted) that are obverse photos: high = this is the portrait side."""
        top = cands[:BASIS_K]
        if not top:
            return 0.0
        c0 = top[0][1]
        w = [(math.exp((c - c0) / HIER_T), f) for _, c, f in top]
        return sum(x for x, f in w if f == 'on') / sum(x for x, _ in w)

    def _identify(self, obv, rev, matches, exclude=frozenset()):
        """-> identification dict or None. Level: type (verified exact type) > ruler > dynasty > mint > date."""
        if not self.hier:
            return None
        if matches and matches[0].get('verified'):
            a = matches[0]['article_id']
            h = self.hier.get(a, {})
            s, e = h.get('s'), h.get('e')
            return {'level': 'type', 'basis': matches[0].get('basis'),
                    'ruler': self._ruler_info(h['a']) if h.get('a') else None, 'ruler_alternatives': [],
                    'ruler_alternatives_tr': [], 'ruler_alternatives_en': [],
                    'dynasty': self._dynasty_info(h['g']) if h.get('g') in self.dynasties else None,
                    'mint': {'name': h['m'], 'share': None} if h.get('m') else None,
                    'date': {'estimate': None, 'from': s, 'to': e if e is not None else s} if s is not None else None,
                    'reverse': None}
        # the portrait photo: the one whose nearest catalog rows are mostly obverse photos (users swap the two)
        best = None
        for name, s in (('obverse', obv), ('reverse', rev)):
            if not s:
                continue
            c = self._hier_candidates(s['embs'], exclude)
            if not c:
                continue
            ow = self._obverse_weight(c)
            if best is None or ow > best[0]:
                best = (ow, name, c)
        if best is None:
            return None
        _, basis, cands = best
        allc = [(a, c) for a, c, _ in cands]
        onc = [(a, c) for a, c, f in cands if f == 'on']
        rv = self._vote(allc, 'a', RULER_K)
        ruler = rv[0] if rv and rv[0][1] >= RULER_SHARE and allc[0][1] >= RULER_MIN_COS else None
        if ruler and os.path.exists(PORTRE_KAPI_FLAG):
            try:
                ruler = self._portre_kapi(ruler, obv if basis == 'obverse' else rev)
            except Exception as e:                  # optional layer: never fails the recognition
                logger.error("lejant: portrait gate failed: %s" % e, exc_info=True)
        dv = self._vote(onc, 'g', DYN_K)
        dyn = dv[0] if (dv and dv[0][1] >= DYN_SHARE and onc[0][1] >= DYN_MIN_COS
                        and dv[0][0] in self.dynasties) else None
        if ruler and not dyn:
            g = self.hier.get(self.by_ruler.get(ruler[0], [None])[0] or -1, {}).get('g')
            dyn = (g, None) if g in self.dynasties else None
        mv = self._vote(onc, 'm', MINT_K)
        mint = mv[0] if mv and mv[0][1] >= MINT_SHARE and onc[0][1] >= MINT_MIN_COS else None
        date = self._date_range(allc) if allc[0][1] >= DATE_MIN_COS else None
        alts = []
        if dyn and not ruler:                           # dynasty only: its two most likely members
            alts = [n for n, _ in rv if self.hier.get(self.by_ruler.get(n, [-1])[0], {}).get('g') == dyn[0]][:2]
        reverse = None
        other = rev if basis == 'obverse' else obv
        if ruler:
            if other is None:
                reverse = {'status': 'not_sent', 'candidates': []}
            else:
                face = 'arka' if basis == 'obverse' else 'on'
                cache: Dict[int, np.ndarray] = {}
                sc = []
                for a in self.by_ruler.get(ruler[0], []):
                    v = self._face_score(other['embs'], a, face, exclude, cache)
                    if v is not None:
                        sc.append((a, v))
                sc.sort(key=lambda x: -x[1])
                top_ok = bool(matches and matches[0].get('verified')
                              and self.hier.get(matches[0]['article_id'], {}).get('a') == ruler[0])
                reverse = {'status': 'verified' if top_ok else 'unverified',
                           'candidates': [{'article_id': int(a),
                                           'title': (self.by_art.get(a) or {}).get('title_tr')
                                           or (self.by_art.get(a) or {}).get('title_en') or 'Unknown',
                                           'score': round(_conf(v), 3)} for a, v in sc[:REV_N]]}
        level = 'ruler' if ruler else 'dynasty' if dyn else 'mint' if mint else 'date' if date else None
        if level is None:                               # nothing reliable to say -> no field at all
            return None
        return {'level': level, 'basis': basis,
                'ruler': self._ruler_info(*ruler) if ruler else None, 'ruler_alternatives': alts,
                'ruler_alternatives_tr': self._alt_names(alts, 'tr'), 'ruler_alternatives_en': self._alt_names(alts, 'en'),
                'dynasty': self._dynasty_info(*dyn) if dyn else None,
                'mint': {'name': mint[0], 'share': round(mint[1], 3)} if mint else None,
                'date': date, 'reverse': reverse}

    async def recognize(self, obverse_bytes: bytes, reverse_bytes: bytes = None,
                        metal: str = None, weight_g: float = None,
                        diameter_mm: float = None, exclude=frozenset()) -> Dict[str, Any]:
        """`exclude`: index rows to ignore — evaluation only (held-out query photos)."""
        if self.encoder is None or self.faiss_index is None:
            return self._stub_response()
        try:
            start = datetime.utcnow()

            metal = METAL_ALIASES.get(str(metal).strip().lower()) if metal else None
            try:
                weight_g = float(str(weight_g).replace(',', '.')) if weight_g not in (None, '') else None
            except Exception:
                weight_g = None
            try:
                diameter_mm = float(str(diameter_mm).replace(',', '.')) if diameter_mm not in (None, '') else None
            except Exception:
                diameter_mm = None

            obv = self._side(obverse_bytes)
            rev = self._side(reverse_bytes) if reverse_bytes else None
            if obv is None and rev is None:
                return self._stub_response()

            # AI11: the same face photographed twice -> answered from the obverse photo alone
            same_face, rev_in = None, rev
            if obv and rev:
                try:
                    same_face = self._same_face(obv, rev, exclude)
                except Exception as e:                  # optional check: never fails the recognition
                    logger.error("AI11 same-face check failed: %s" % e, exc_info=True)
                if same_face is not None:
                    rev = None

            resp = self._answer(obv, rev, rev_in, same_face, metal, weight_g, diameter_mm, exclude, start)
            if ROT_ENABLED:
                try:
                    resp = self._rotation_pass(resp, obv, rev, rev_in, same_face, metal, weight_g, diameter_mm,
                                               exclude, start)
                except Exception as e:          # optional layer: the first answer stands
                    logger.error("AI14 rotation pass failed: %s" % e, exc_info=True)
            return resp
        except Exception as e:
            logger.error("Recognition failed: %s" % e, exc_info=True)
            return self._stub_response()

    def _rotated_side(self, side):
        """AI14: the side with its coin crop's embeddings at ROT_ANGLES added (photos and SIFT features are shared)."""
        if side is None:
            return None
        crop = side['vimg']
        h, w = crop.shape[:2]
        turned = dict(side)
        turned['embs'] = list(side['embs'])
        for deg in ROT_ANGLES:
            M = cv2.getRotationMatrix2D((w / 2, h / 2), -deg, 1.0)
            c, n = abs(M[0, 0]), abs(M[0, 1])
            nw, nh = int(h * n + w * c), int(h * c + w * n)
            M[0, 2] += nw / 2 - w / 2
            M[1, 2] += nh / 2 - h / 2
            turned['embs'].append(self._embed(cv2.warpAffine(crop, M, (nw, nh), borderValue=ROT_FILL)))
        return turned

    def _rotation_pass(self, resp, obv, rev, rev_in, same_face, metal, weight_g, diameter_mm, exclude, start):
        """AI14: -> the second-pass answer when it verified a candidate (ROT_ADOPT), else `resp` untouched."""
        if resp.get('verified') or resp.get('modern_coin') or resp.get('method') == 'stub' \
                or (resp.get('world_coin') or {}).get('level') == 'named' \
                or resp.get('no_match_reason') in ('no_coin_detected', 'low_detail_surface', 'modern_coin'):
            return resp
        if (datetime.utcnow() - start).total_seconds() > ROT_MAX_ELAPSED:
            logger.info("AI14: second pass skipped, over the time budget")
            return resp
        t0 = time.time()
        again = self._answer(self._rotated_side(obv), self._rotated_side(rev), rev_in, same_face, metal, weight_g,
                             diameter_mm, exclude, start, modern_gate=False)
        adopted = bool(again.get('verified')) or ROT_ADOPT == 'always'
        logger.info("AI14: second pass %d ms verified=%s adopted=%s top art=%s" %
                    ((time.time() - t0) * 1000, again.get('verified'), adopted,
                     again['matches'][0]['article_id'] if again.get('matches') else None))
        if not adopted:
            return resp
        again['quality']['rotation_pass'] = True
        return again

    def _answer(self, obv, rev, rev_in, same_face, metal, weight_g, diameter_mm, exclude, start, modern_gate=True):
        """Search, verify and build the response for prepared sides (AI14: run again with the coin turned)."""
        try:
            fused, obv_best, rev_best, swapped = self._fuse(obv, rev, exclude, with_swap=True)

            if metal or weight_g or diameter_mm:
                fused = {a: d + self._attr_adjust(a, metal, weight_g, diameter_mm)
                         for a, d in fused.items()}

            ranked = sorted(fused.items(), key=lambda kv: kv[1], reverse=True)

            # ---- Faz D: verify the top candidates, promote the verified group ----
            inl: Dict[int, Tuple[int, int]] = {}
            verified: Dict[int, int] = {}
            checked = missing = precomputed = 0
            t_ver = time.time()
            if VERIFY_ENABLED and self._pool is not None and ranked:
                try:
                    inl, checked, missing, precomputed = self._verify(
                        obv, rev, [a for a, _ in ranked[:VERIFY_K]], swapped, exclude)
                except Exception as e:
                    logger.error("Faz D verification failed: %s" % e, exc_info=True)
                    inl = {}
            verify_ran = checked > 0 and missing <= checked     # photos available -> result is meaningful
            verify_ms = int((time.time() - t_ver) * 1000)
            if verify_ran and inl:
                tot = {a: io + ia for a, (io, ia) in inl.items()}
                best = max(tot, key=lambda a: (tot[a], fused[a]))
                # records sharing the very same photo score identically: they are not rivals
                same = lambda a: abs(fused[a] - fused[best]) <= TIE_EPS  # noqa: E731
                rival = max([v for a, v in tot.items() if not same(a)] or [0])
                if tot[best] >= VERIFIED_MIN or (tot[best] >= VERIFIED_REL_MIN
                                                 and tot[best] >= VERIFIED_REL_RATIO * max(rival, 1)):
                    group = [a for a, v in tot.items() if v >= tot[best] / VERIFY_GROUP_RATIO
                             and (a == best or same(a) or v >= VERIFIED_MIN)]
                    group.sort(key=lambda a: (tot[a], fused[a]), reverse=True)
                    verified = {a: tot[a] for a in group}
                    ranked = [(a, fused[a]) for a in group] + [(a, d) for a, d in ranked if a not in verified]

            # ---- Asama 1: collapse an indistinguishable top group ----
            # Candidates within TIE_EPS of the leader cannot be told apart by the image
            # at all, so no ordering among them is meaningful.
            # Only candidates that survive MIN_CONF can be tied: otherwise tie_size would
            # count articles that never reach the response.
            tied_ids = []
            if ranked and _conf(ranked[0][1]) >= MIN_CONF:
                d_top = ranked[0][1]
                tied_ids = [a for a, d in ranked
                            if (d_top - d) <= TIE_EPS and _conf(d) >= MIN_CONF]
            is_tied = len(tied_ids) >= TIE_MIN
            tied_set = set(tied_ids) if is_tied else set()

            def _int(v):
                try:
                    return int(v)
                except Exception:
                    return None

            # A tied group must be shown whole: otherwise the record the photo actually
            # belongs to can be pushed past TOP_N by its own duplicates (measured).
            limit = min(max(TOP_N, len(tied_ids)), TIE_MAX_SHOW) if is_tied else TOP_N

            def _basis(oc, rc):
                """Which photo carries the candidate (AI4): a face well ahead of the other."""
                if rc is None:
                    return 'obverse'
                if oc is None:
                    return 'reverse'
                if oc - rc >= BASIS_GAP:
                    return 'obverse'
                if rc - oc >= BASIS_GAP:
                    return 'reverse'
                return 'both'

            def _entry(a, d, conf, rank, in_tie):
                m = self.by_art.get(a, {})
                h = self.hier.get(a, {})                # Hedef 2: catalog ruler / mint / dates
                oc = _conf(obv_best[a]) if a in obv_best else None
                rc = _conf(rev_best[a]) if a in rev_best else None
                title = m.get('title_tr') or m.get('title_en') or 'Unknown'
                pre = (m.get('authority_name'), h.get('a'))
                # While tied, confidence states how sure we are of the IDENTIFICATION,
                # not of the visual match; visual_score keeps the unmodified value.
                return {
                    'rank': rank,
                    'article_id': int(a),
                    'title': title,
                    'title_tr': self._display_title(title, pre, h.get('a'), 'tr'),
                    'title_en': self._display_title(title, pre, h.get('a'), 'en'),
                    'confidence': min(conf, TIE_CONF_CAP) if in_tie else conf,
                    'visual_score': conf,
                    'tied_with': [int(x) for x in tied_ids if x != a] if in_tie else None,
                    'ocr_score': None,
                    'obverse_score': oc,
                    'reverse_score': rc,
                    'basis': _basis(oc, rc),
                    'verified': a in verified,
                    'inliers_obverse': inl[a][0] if a in inl else None,
                    'inliers_reverse': inl[a][1] if a in inl else None,
                    'distance': float(d),
                    'image_type': None,
                    'region': m.get('region_code'),
                    'mint_name': m.get('mint_name') or h.get('m'),
                    'authority_name': m.get('authority_name') or h.get('a'),
                    'material': m.get('material'),
                    'date_from': _int(m.get('date_from')) if m.get('date_from') is not None else h.get('s'),
                    'date_to': _int(m.get('date_to')) if m.get('date_to') is not None else h.get('e'),
                }

            matches = []
            for a, d in ranked:
                conf = _conf(d)
                if a in verified:
                    conf = max(conf, self._verified_conf(verified[a]))
                elif verify_ran:
                    conf = min(conf, UNVERIFIED_CAP)
                if conf < MIN_CONF:
                    break
                matches.append(_entry(a, d, conf, len(matches) + 1, a in tied_set))
                if len(matches) >= limit:
                    break

            # ---- quality + fallback reasons ----
            sides = [s for s in (obv, rev) if s is not None]
            any_detected = any(s['detected'] for s in sides)
            all_low_detail = all(s['sharpness'] < SHARP_MIN for s in sides)
            top = matches[0]['confidence'] if matches else 0.0

            no_match = not matches
            reason = None
            if no_match:
                if not any_detected:
                    reason = 'no_coin_detected'
                elif all_low_detail:
                    reason = 'low_detail_surface'
                else:
                    reason = 'below_confidence'
            elif is_tied:
                # An exact tie is the most ambiguous case there is, so it is reported
                # regardless of how high the visual score climbed. The pre-existing
                # AMBIG_TOP gate silently excluded exactly these (top1 was 1.0).
                reason = 'ambiguous_match'
            elif top < QUALITY_CONF:
                if not any_detected:
                    reason = 'no_coin_detected'
                elif all_low_detail:
                    reason = 'low_detail_surface'
                elif len(matches) > 1 and (top - matches[1]['confidence']) < AMBIG_MARGIN and top < AMBIG_TOP:
                    reason = 'ambiguous_match'

            if verify_ran and matches and not verified and reason is None:
                reason = UNVERIFIED_REASON

            # AI12 / ADR-009 K2: nothing matched, or only an unverified weak candidate -> is the photo a modern Turkish
            # coin (legend OCR)? Never on a verified match, so a false alarm (0 / 2,359 ancient photos measured) can at
            # worst hide a "may not be certain" candidate below MODERN_UNVERIFIED_MAX. When it fires the ancient
            # candidates and the identification card are withheld (wrong information for a modern coin).
            modern_coin, world_coin = None, None
            if modern_gate and modern_kapi is not None and (no_match or (not verified and top < MODERN_UNVERIFIED_MAX)):
                faces = [s['vraw'] if s.get('vraw') is not None else s['vimg'] for s in (obv, rev) if s is not None]
                if hasattr(modern_kapi, 'kontrol2'):        # AI17: the same reading also answers "another country's coin?"
                    modern_coin, world_coin = modern_kapi.kontrol2(faces)
                else:
                    modern_coin = modern_kapi.kontrol(faces)
                if modern_coin:
                    reason = 'modern_coin'
                    matches, no_match, top = [], True, 0.0
                    is_tied, tied_ids = False, []

            # AI17 / ADR-014: a modern coin of another country, NAMED from its legend (country or currency family) ->
            # the ancient candidates, the near list and the cards are withheld, as for a modern Turkish coin. The
            # reason is one the published apps already explain ('out_of_catalog': "the catalogue covers only coins
            # struck at ancient mints ..."); the details travel in `world_coin`. The 'possible' level (a bare year,
            # nothing else) changes NOTHING in the answer - it only adds the hint for apps that know the field.
            world_named = bool(world_coin) and world_coin.get('level') == 'named'
            if world_named:
                reason = 'out_of_catalog'
                matches, no_match, top = [], True, 0.0
                is_tied, tied_ids = False, []

            # Kapsam: an unverified weak candidate list is withheld; the coin is most likely outside the catalog
            if (not modern_coin and verify_ran and matches and not verified and top < SCOPE_MAX
                    and not str(matches[0].get('title_en') or matches[0].get('title') or '').startswith('Price ')
                    and os.path.exists(SCOPE_FLAG)):
                reason = 'out_of_catalog'
                matches, no_match, top = [], True, 0.0
                is_tied, tied_ids = False, []

            # Roma başvuru K: the reference fits at least as well as the catalogue -> outside the catalogue
            roma_p, roma_fit = None, False
            if (not verified and ranked and reason not in ('no_coin_detected', 'modern_coin') and not world_named
                    and os.path.exists(ROMA_FLAG)):
                try:
                    ref = self._roma_load()
                    if ref is not None:
                        roma_p = ref.score(obv['embs'] if obv else None, rev['embs'] if rev else None)
                        s_ref, s_cat = float(roma_p.max()), float(ranked[0][1])
                        roma_fit = (s_ref - s_cat) >= ROMA_K
                        logger.info("roma: ref=%.4f cat=%.4f diff=%+.4f fit=%s reason=%s" % (
                            s_ref, s_cat, s_ref - s_cat, roma_fit, reason))
                        if roma_fit and reason != 'out_of_catalog':
                            reason = 'out_of_catalog'
                            matches, no_match, top = [], True, 0.0
                            is_tied, tied_ids = False, []
                except Exception as e:                  # optional layer: never fails the recognition
                    logger.error("roma: scoring failed: %s" % e, exc_info=True)
                    roma_p, roma_fit = None, False

            # AI4: nothing reached MIN_CONF -> still offer the closest candidates, separately
            near = []
            if no_match and reason not in ('no_coin_detected', 'modern_coin') and not world_named \
                    and (reason != 'out_of_catalog' or os.path.exists(SCOPE_NEAR_FLAG)):       # C3
                for a, d in ranked[:NEAR_N]:
                    conf = min(_conf(d), UNVERIFIED_CAP)
                    if conf < NEAR_MIN_CONF:
                        break
                    near.append(_entry(a, d, conf, len(near) + 1, False))

            # ADR-012: what tells the shown candidates apart (optional layer, never fails the recognition)
            if os.path.exists(AYIRT_FLAG):
                self._ayirt_load()                  # cheap mtime check; reloads only after the data file changed
                if self.ayirt is not None:
                    try:
                        self.ayirt.annotate(matches if matches else near)
                    except Exception as e:
                        logger.error("ADR-012: distinguish failed: %s" % e, exc_info=True)

            # Hedef 2: what the photo still tells (never for a frame without a coin)
            ident = None
            if reason not in ('no_coin_detected', 'modern_coin') and not world_named:
                try:
                    ident = self._identify(obv, rev, matches, exclude)
                except Exception as e:                  # optional layer: never fails the recognition
                    logger.error("Hedef 2: identification failed: %s" % e, exc_info=True)
                try:                                    # Lejant + portre (2026-11-25)
                    ident = self._lejant_ust(ident, obv, rev, verified)
                except Exception as e:
                    logger.error("lejant: failed: %s" % e, exc_info=True)

            # Roma başvuru: nearest reference types + the portrait named from them (see ROMA_FLAG)
            reference = []
            if roma_p is not None and roma_fit and reason == 'out_of_catalog' and _conf(float(roma_p.max())) >= MIN_CONF:
                try:
                    ident, reference = self._roma_card(ident, self._roma_load(), roma_p)
                except Exception as e:                  # optional layer: never fails the recognition
                    logger.error("roma: card failed: %s" % e, exc_info=True)
                    reference = []

            # Faz 0 A1: the ruler the legend named reorders the shown candidates (unverified answers only). A tied group
            # may lose members past the limit to candidates of the named ruler: the legend tells them apart, the image
            # could not.
            if not verified and (matches or near) and os.path.exists(SUZGEC_FLAG):
                try:
                    karar = next((s.get('lejant_karar') for s in (obv, rev) if s and s.get('lejant_karar')), None)
                    name = karar.get('ruler') if karar else None
                    new = self._ruler_filter(ranked, name) if name else None
                    if new is not None:
                        before = (matches or near)[0]['article_id']
                        if matches:
                            out = []
                            for a, d in new:
                                conf = _conf(d)
                                if verify_ran:
                                    conf = min(conf, UNVERIFIED_CAP)
                                if conf < MIN_CONF:
                                    continue
                                out.append(_entry(a, d, conf, len(out) + 1, a in tied_set))
                                if len(out) >= limit:
                                    break
                            if out:
                                matches, top = out, out[0]['confidence']
                        else:
                            out = []
                            for a, d in new:
                                conf = min(_conf(d), UNVERIFIED_CAP)
                                if conf < NEAR_MIN_CONF:
                                    continue
                                out.append(_entry(a, d, conf, len(out) + 1, False))
                                if len(out) >= NEAR_N:
                                    break
                            if out:
                                near = out
                        if os.path.exists(AYIRT_FLAG) and self.ayirt is not None:
                            try:
                                self.ayirt.annotate(matches if matches else near)
                            except Exception as e:
                                logger.error("ADR-012: distinguish failed: %s" % e, exc_info=True)
                        logger.info("A1: ruler=%s top %s -> %s" % (name, before, (matches or near)[0]['article_id']))
                except Exception as e:                  # optional layer: never fails the recognition
                    logger.error("A1: ruler filter failed: %s" % e, exc_info=True)

            quality = {}
            if obv:
                quality['obverse'] = {'coin_detected': obv['detected'], 'sharpness': obv['sharpness']}
            if rev_in:
                quality['reverse'] = {'coin_detected': rev_in['detected'], 'sharpness': rev_in['sharpness']}
            if same_face is not None:
                quality['same_face'] = True             # AI11: the second photo shows the same face, not used

            end = datetime.utcnow()
            logger.info("recognize(faz%s%s): sides=%d top art=%s conf=%.3f reason=%s tie=%d "
                        "verified=%d top_inl=%s checked=%d missing=%d lf=%d verify_ms=%d near=%d ident=%s:%s "
                        "same=%s" %
                        ('C' if (obv and rev and FUSION_MODE == 'exact') else 'A',
                         'D' if verify_ran else '',
                         len(sides), matches[0]['article_id'] if matches else None, top, reason,
                         len(tied_ids) if is_tied else 0, len(verified),
                         max(verified.values()) if verified else None, checked, missing, precomputed,
                         verify_ms, len(near), ident and ident['level'],
                         ident and ((ident.get('ruler') or {}).get('name') or (ident.get('dynasty') or {}).get('id')
                                    or (ident.get('mint') or {}).get('name')), same_face))
            return {
                'matches': matches,
                'confidence': top,
                'ambiguous': is_tied,
                'tie_size': len(tied_ids) if is_tied else 0,
                'tied_articles': [int(a) for a in tied_ids] if is_tied else [],
                'method': ('dinov3_sam2_fazABC' if FUSION_MODE == 'exact' else 'dinov3_sam2_fazAB')
                          + ('D' if verify_ran else '') + ('E' if self.proj is not None else ''),
                'verified': bool(verified),
                'near_matches': near,
                'identification': ident,
                'reference_matches': reference,         # Roma başvuru: nearest types outside the catalogue (or [])
                'modern_coin': modern_coin,             # AI12: {country, unit, denomination, year} or None
                'world_coin': world_coin,               # AI17: {level, country, family, unit, denomination, year} or None
                'processing_time_ms': int((end - start).total_seconds() * 1000),
                'ocr_extracted': None,
                'no_match': no_match,
                'no_match_reason': reason,
                'quality': quality,
                'timestamp': end,
            }
        except Exception as e:
            logger.error("Recognition failed: %s" % e, exc_info=True)
            return self._stub_response()

    def _stub_response(self) -> Dict[str, Any]:
        return {
            'matches': [{
                'rank': 1, 'article_id': 0, 'title': 'Models not loaded (STUB DATA)',
                'confidence': 0.0, 'visual_score': 0.0, 'ocr_score': None,
                'obverse_score': None, 'reverse_score': None, 'distance': 999.0,
                'image_type': None, 'region': 'Unknown', 'mint_name': None,
                'authority_name': None, 'material': None, 'date_from': None, 'date_to': None,
            }],
            'confidence': 0.0, 'method': 'stub', 'processing_time_ms': 0,
            'ocr_extracted': None, 'no_match': True, 'no_match_reason': 'service_unavailable',
            'quality': {}, 'timestamp': datetime.utcnow(),
        }

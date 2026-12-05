# app_patch — CANLI /opt/ai_service/app_patch kopyası (2026-08-24, Faz A)

- `recognition.py` → VPS'te container'a mount: `/opt/ai_service/app_patch/recognition.py -> /app/app/services/recognition.py`. Değişiklik sonrası sadece `docker restart numistr_ai` (recreate YAPMA — pip kurulumları gider).
- `api_schemas_recognition.py` → container İÇİNDE `/app/app/api/schemas/recognition.py` (mount değil): `docker cp` ile güncellenir.
- Rollback yedekleri VPS'te: `app_patch/recognition.py.backup_fazA_*`, `app_patch/schema_recognition.py.backup_fazA_*`.
- Faz A içeriği: yüz-başına arama + makale füzyonu (0.45 ön/0.55 arka), ham+segment çift embedding (index HAM görsellerle build edilmiş — build≡serve düzeltmesi), eşik MIN_CONF=0.30 / TOP_N=5, nedenli no_match (no_coin_detected|low_detail_surface|below_confidence|ambiguous_match) + quality metrikleri.
- **AI12 modern para kapısı (2026-10-15, ADR-009):** `modern_kapi.py` → container İÇİNDE `/app/app/services/modern_kapi.py`
  (mount değil, `docker cp`); OCR paketi `rapidocr_onnxruntime` 1.4.4 → container İÇİNDE `/opt/pylib_ocr` (`docker cp`,
  VPS kalıcı kaynağı `/opt/ai_service/pylib_ocr`). Kapı **bayrak dosyasıyla** açılır: `/opt/ai_service/index/modern_gate.on` (container'da
  `/app/index/…`, her istekte bakılır — restart gerekmez; silmek = kapatmak). Ortam değişkeni `MODERN_GATE=1` yalnız atılabilir
  sınama konteynerinde. Kurallar `scripts/ai_eval/modern_kapi/kapi.py` v2 ile birebir (`esdeger_denetim.py`); kuralı önce orada ölç.
- **ADR-012 kısa liste ayırt edici ayrıntı (2026-11, dal `feature/ai-ayirt-edici`, CANLI DEĞİL):** `distinguish.py` → container İÇİNDE
  `/app/app/services/distinguish.py` (mount değil, `docker cp`); NumisTR `scripts/ai1/distinguish.py` ile **birebir aynı** olmalı
  (md5 karşılaştır; ölçüm orada). Veri `/opt/ai_service/index/ayirt_veri.json` (NumisTR `scripts/ai1/ayirt_veri.py` üretir; açılışta
  yüklenir, dosya değişince sonraki istekte kendiliğinden yeniden yüklenir → **atomik `mv` ile koy, restart gerekmez**; bozuk dosyada
  önceki veri kalır). Katman **bayrak dosyasıyla** açılır: `/opt/ai_service/index/ayirt.on` (her istekte bakılır;
  silmek = kapatmak, restart gerekmez). Şemada `CoinMatch.distinguish`. Joomla `formatResults` adayı olduğu gibi geçirir.
- **AI17 dünya paraları kapısı (2026-12-06, ADR-014):** Türk parası kuralı açmadıysa aynı okumalar (ek OCR yok)
  `dunya_kural.py` ile değerlendirilir (`modern_kapi.kontrol2`). `dunya_kural.py` → container İÇİNDE
  `/app/app/services/dunya_kural.py` (mount değil, `docker cp`); ana depodaki `scripts/ai_eval/modern_kapi/dunya_kural.py`
  dosyasının **birebir kopyasıdır** (kuralı önce orada ölç; eşitlik `dunya_esdeger.py`, yerel sınama `dunya_kapi_yerel_sinama.py`).
  İki bayrak dosyası (her istekte bakılır, restart gerekmez): `/opt/ai_service/index/world_gate.on` (adlı düzey: ülke / para ailesi
  yazıdan ya da yıl + kısa ülke işaretinden) ve `/opt/ai_service/index/world_gate_possible.on` (olası düzey: yalnız yalın yıl;
  adlı düzey açıkken geçerli). Yanıt: adlıda `no_match_reason=out_of_catalog` + adaysız + `world_coin`; olasıda yanıtın gerisi
  değişmez, yalnız `world_coin` eklenir. Şema alanı `world_coin` (`api_schemas_recognition.py`, `docker cp`).


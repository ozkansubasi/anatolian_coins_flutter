"""AI17 — dünya paraları kapısı: OCR çıktısından "bu güncel bir madeni para" + ülke / birim / değer / yıl (2026-12-05).

`kapi.py` (AI12, modern Türk parası) ile aynı katman ayrımı: burada yalnız KARAR vardır (saf Python, metin → sözlük).
Okuma (`olc.py`) değişmez; aynı ham çıktılar hem Türk hem dünya kuralıyla değerlendirilir.

Sürümler (hangi ölçümün hangi sürümle yapıldığı raporda yazılır):
  v0 = AYARLAMASIZ taslak: sözcükler ve eşikler yabancı para okumaları GÖRÜLMEDEN yazıldı (ön ölçüme göre: 7+ harfli
       sözcüklerde antik okumalarda en yüksek benzerlik 75 → eşik 85; 6 harfliler 83'e çıktığı için yalnız tam sözcük).
  v1 = birinci indirme turunun (431 görsel) okumalarına bakılarak genişletildi → o turda ölçülen oran İYİMSERDİR;
       dürüst ölçü, hiç bakılmamış ikinci turdaki orandır. Değişenler: rakama yapışık birimler ("20CENT", "CANADA1946"),
       İngiliz hükümdar adları / unvanları ayrı sahipte (Kanada / Avustralya paralarında da geçer; ülkeyi tek başına
       belirlemez), "ONE CENT" gibi birimler ABD'ye özgü sayılmaz, uzun deyimlerde eşik 80, 6 harfli ülke adları
       birleştirilmiş metinde TAM alt dizi olarak aranır.

  v2 = v1 + iki ek (kullanıcı kararı 6 Ara 2026, "3 uygun"; ölçüm claudedocs/ai-dunya-paralari-kapisi-2026-12-05.md § 11):
         (a) "yıl + kısa ülke işareti": iki ya da daha çok harfli avro ülke işareti (BE, FI, RF, IR / RI, ELRE, EBPO, ESTI)
             AYNI YÜZDE iki okumada görülen 1999–2030 yılıyla birlikteyse → adlı düzey, ülke işaretten;
         (b) "yalın yıl": yalnız dört haneden oluşan yıl bir yüzün iki okumasında görüldüyse ve başka kanıt yoksa →
             OLASI düzey, ülkesiz ("güncel bir madeni para olabilir"). "2015.x.8" gibi envanter numaraları sayılmaz.
         v1'in sözcük tabloları ve eşikleri DEĞİŞMEDİ. Canlıda çalışan sürüm budur (`karar_dunya_v2`); bu dosya servise
         olduğu gibi kopyalanır (ai_service/app_patch/dunya_kural.py; eşitlik: dunya_esdeger.py).

Kanıt türleri:
  guclu  : birleştirilmiş metinde bulanık alt dizi (partial_ratio >= eşik; eşik 100 = tam alt dizi)
  tam    : yalnız TAM sözcük (baştaki / sondaki rakamlar atıldıktan sonra)
  yil    : 1800–2030 arası dört haneli sayı. YALNIZ EK BİLGİDİR, kapıyı tek başına açmaz (kullanıcı kararı, 5 Ara 2026:
           "yılı yalnız ek bilgi olarak kullan"). Neden: fotoğraftaki etiket / envanter numarası yıl sanılabiliyor
           (müze etiketli Osmanlı fotoğraflarında "2015.x.8" → 63 görsel). `yil_tek_basina=True` yalnız karşılaştırma içindir.
"""
import re

try:                                        # ölçüm ortamı (scripts/ai_eval/modern_kapi)
    from kapi import _partial, normal
except ImportError:                         # servis içi: bu dosya konteynerde app/services/dunya_kural.py olarak durur;
    try:                                    # normal / _partial, kapi.py ile birebir aynı olan modern_kapi.py'den gelir
        from app.services.modern_kapi import _partial, normal
    except ImportError:
        from modern_kapi import _partial, normal

# ------------------------------------------------------------------------------------------------ v0 (ayarlamasız)
TABLO_V0 = [
    ("US", "UNITEDSTATES", "guclu", 85), ("US", "STATESOFAMERICA", "guclu", 85), ("US", "AMERICA", "guclu", 88),
    ("US", "INGODWETRUST", "guclu", 85), ("US", "EPLURIBUSUNUM", "guclu", 85), ("US", "LIBERTY", "guclu", 88),
    ("US", "QUARTERDOLLAR", "guclu", 85), ("US", "HALFDOLLAR", "guclu", 85), ("US", "ONEDIME", "guclu", 88),
    ("US", "ONECENT", "guclu", 88), ("US", "FIVECENTS", "guclu", 88), ("US", "MONTICELLO", "guclu", 85),
    ("GB", "ELIZABETH", "guclu", 85), ("GB", "CHARLESIII", "guclu", 88), ("GB", "GEORGIVS", "guclu", 88),
    ("GB", "DGREGFD", "guclu", 88), ("GB", "DEIGRATIA", "guclu", 88), ("GB", "NEWPENCE", "guclu", 88),
    ("GB", "NEWPENNY", "guclu", 88), ("GB", "TWOPENCE", "guclu", 88), ("GB", "FIVEPENCE", "guclu", 88),
    ("GB", "TENPENCE", "guclu", 88), ("GB", "TWENTYPENCE", "guclu", 85), ("GB", "FIFTYPENCE", "guclu", 85),
    ("GB", "ONEPOUND", "guclu", 88), ("GB", "TWOPOUNDS", "guclu", 88), ("GB", "SHILLING", "guclu", 88),
    ("GB", "SIXPENCE", "guclu", 88), ("GB", "HALFPENNY", "guclu", 85), ("GB", "FARTHING", "guclu", 88),
    ("GB", "PENCE", "tam", 0), ("GB", "PENNY", "tam", 0), ("GB", "POUND", "tam", 0), ("GB", "POUNDS", "tam", 0),
    ("CA", "CANADA", "tam", 0), ("CA", "DGREGINA", "guclu", 88),
    ("AU", "AUSTRALIA", "guclu", 85), ("NZ", "NEWZEALAND", "guclu", 85),
    ("EU", "EUROCENT", "guclu", 88), ("EU", "EURO", "tam", 0),
    ("DE", "BUNDESREPUBLIK", "guclu", 85), ("DE", "DEUTSCHLAND", "guclu", 85), ("DE", "PFENNIG", "guclu", 88),
    ("DE", "DEUTSCHEMARK", "guclu", 85),
    ("FR", "REPUBLIQUE", "guclu", 85), ("FR", "FRANCAISE", "guclu", 85), ("FR", "LIBERTEEGALITE", "guclu", 85),
    ("FR", "FRATERNITE", "guclu", 85), ("FR", "CENTIMES", "guclu", 88), ("FR", "FRANCS", "tam", 0), ("FR", "FRANC", "tam", 0),
    ("IT", "REPUBBLICA", "guclu", 85), ("IT", "ITALIANA", "guclu", 88), ("IT", "LIRE", "tam", 0),
    ("ES", "ESPANA", "tam", 0), ("ES", "PESETAS", "guclu", 88), ("ES", "JUANCARLOS", "guclu", 85),
    ("NL", "NEDERLANDEN", "guclu", 85), ("NL", "KONINGIN", "guclu", 88), ("NL", "BEATRIX", "guclu", 88),
    ("NL", "WILLEMALEXANDER", "guclu", 85), ("NL", "GULDEN", "tam", 0),
    ("BE", "BELGIQUE", "guclu", 88), ("BE", "BELGIE", "tam", 0), ("BE", "BELGIEN", "guclu", 88),
    ("AT", "OSTERREICH", "guclu", 85), ("AT", "SCHILLING", "guclu", 88),
    ("PT", "PORTUGUESA", "guclu", 85), ("PT", "PORTUGAL", "guclu", 88),
    ("IE", "EIRE", "tam", 0), ("FI", "SUOMI", "tam", 0), ("FI", "FINLAND", "guclu", 88), ("EE", "EESTI", "tam", 0),
    ("LV", "LATVIJA", "guclu", 88), ("LT", "LIETUVA", "guclu", 88), ("SI", "SLOVENIJA", "guclu", 85),
    ("SK", "SLOVENSKO", "guclu", 85), ("HR", "HRVATSKA", "guclu", 85), ("MT", "MALTA", "tam", 0),
    ("CY", "KIBRIS", "tam", 0), ("LU", "LETZEBUERG", "guclu", 85), ("LU", "LUXEMBOURG", "guclu", 85),
    ("XX", "DOLLARS", "guclu", 88), ("XX", "DOLLAR", "tam", 0), ("XX", "CENTS", "tam", 0), ("XX", "CENT", "tam", 0),
]

# ------------------------------------------------------------------------------------------------ v1
# Sahipler: ülke kodu · GB = sterlin birimleri (ülke adı yazmaz) · UKM = İngiliz hükümdarı / unvanı (ülkeyi belirlemez)
#           EU = avro ortak yüzü · XX = birçok ülkede ortak birim
TABLO_V1 = [
    # ---- ABD
    ("US", "UNITEDSTATES", "guclu", 85), ("US", "STATESOFAMERICA", "guclu", 80), ("US", "AMERICA", "guclu", 88),
    ("US", "INGODWETRUST", "guclu", 80), ("US", "WETRUST", "guclu", 88), ("US", "EPLURIBUSUNUM", "guclu", 80),
    ("US", "LIBERTY", "guclu", 88), ("US", "QUARTERDOLLAR", "guclu", 80), ("US", "HALFDOLLAR", "guclu", 85),
    ("US", "ONEDIME", "guclu", 88), ("US", "MONTICELLO", "guclu", 85),
    # ---- İngiliz hükümdarı / unvanı (Birleşik Krallık + Kanada, Avustralya, Yeni Zelanda… paralarında ortak)
    ("UKM", "ELIZABETH", "guclu", 85), ("UKM", "CHARLESIII", "guclu", 88), ("UKM", "GEORGIVS", "guclu", 88),
    ("UKM", "GEORGIUS", "guclu", 88), ("UKM", "EDWARDVS", "guclu", 88), ("UKM", "GULIELMUS", "guclu", 88),
    ("UKM", "DEIGRATIA", "guclu", 88), ("UKM", "GRATIAREGINA", "guclu", 85), ("UKM", "DGREGFD", "guclu", 88),
    ("UKM", "DGREGINA", "guclu", 88), ("UKM", "FIDEIDEF", "guclu", 88), ("UKM", "REXETIND", "guclu", 88),
    ("UKM", "BRITTOMN", "guclu", 88), ("UKM", "BRITTREG", "guclu", 88), ("UKM", "HONISOIT", "guclu", 88),
    ("UKM", "MALYPENSE", "guclu", 88), ("UKM", "INDIMP", "guclu", 100), ("UKM", "OMNREX", "guclu", 100),
    # ---- sterlin birimleri (Birleşik Krallık; eski Avustralya / Yeni Zelanda paralarında da var → ülke adı varsa o kazanır)
    ("GB", "NEWPENCE", "guclu", 88), ("GB", "NEWPENNY", "guclu", 88), ("GB", "TWOPENCE", "guclu", 88),
    ("GB", "FIVEPENCE", "guclu", 88), ("GB", "TENPENCE", "guclu", 88), ("GB", "TWENTYPENCE", "guclu", 85),
    ("GB", "FIFTYPENCE", "guclu", 85), ("GB", "ONEPOUND", "guclu", 88), ("GB", "TWOPOUNDS", "guclu", 88),
    ("GB", "SIXPENCE", "guclu", 88), ("GB", "THREEPENCE", "guclu", 88), ("GB", "HALFPENNY", "guclu", 85),
    ("GB", "HALFCROWN", "guclu", 88), ("GB", "FARTHING", "guclu", 88),
    ("GB", "PENCE", "tam", 0), ("GB", "PENNY", "tam", 0), ("GB", "POUND", "tam", 0), ("GB", "POUNDS", "tam", 0),
    ("GB", "SHILLING", "tam", 0), ("GB", "SHILLINGS", "tam", 0), ("GB", "CROWN", "tam", 0), ("GB", "FLORIN", "tam", 0),
    # ---- Kanada / Avustralya / Yeni Zelanda
    ("CA", "CANADA", "guclu", 100), ("AU", "AUSTRALIA", "guclu", 85), ("NZ", "NEWZEALAND", "guclu", 85),
    # ---- avro ortak yüzü
    ("EU", "EUROCENT", "guclu", 88), ("EU", "EURO", "tam", 0), ("EU", "EUROS", "tam", 0),
    # ---- avro ülke yüzleri ve eski paralar
    ("DE", "BUNDESREPUBLIK", "guclu", 85), ("DE", "DEUTSCHLAND", "guclu", 85), ("DE", "PFENNIG", "guclu", 88),
    ("DE", "DEUTSCHEMARK", "guclu", 85),
    ("FR", "REPUBLIQUE", "guclu", 85), ("FR", "FRANCAISE", "guclu", 85), ("FR", "LIBERTEEGALITE", "guclu", 80),
    ("FR", "FRATERNITE", "guclu", 85), ("FR", "CENTIMES", "guclu", 88), ("FR", "FRANCS", "tam", 0), ("FR", "FRANC", "tam", 0),
    ("IT", "REPUBBLICA", "guclu", 85), ("IT", "ITALIANA", "guclu", 88), ("IT", "LIRE", "tam", 0),
    ("ES", "ESPANA", "guclu", 100), ("ES", "PESETAS", "guclu", 88), ("ES", "JUANCARLOS", "guclu", 85),
    ("NL", "NEDERLANDEN", "guclu", 85), ("NL", "KONINGIN", "guclu", 88), ("NL", "BEATRIX", "guclu", 88),
    ("NL", "WILLEMALEXANDER", "guclu", 80), ("NL", "GULDEN", "tam", 0),
    ("BE", "BELGIQUE", "guclu", 88), ("BE", "BELGIE", "guclu", 100), ("BE", "BELGIEN", "guclu", 88),
    ("AT", "OSTERREICH", "guclu", 85), ("AT", "SCHILLING", "tam", 0),
    ("PT", "PORTUGUESA", "guclu", 85), ("PT", "PORTUGAL", "guclu", 88),
    ("IE", "EIRE", "tam", 0), ("FI", "SUOMI", "tam", 0), ("FI", "FINLAND", "guclu", 88), ("EE", "EESTI", "tam", 0),
    ("LV", "LATVIJA", "guclu", 88), ("LT", "LIETUVA", "guclu", 88), ("SI", "SLOVENIJA", "guclu", 85),
    ("SK", "SLOVENSKO", "guclu", 85), ("HR", "HRVATSKA", "guclu", 85), ("MT", "MALTA", "tam", 0),
    ("CY", "KIBRIS", "guclu", 100), ("LU", "LETZEBUERG", "guclu", 85), ("LU", "LUXEMBOURG", "guclu", 85),
    ("AD", "ANDORRA", "guclu", 88), ("SM", "SANMARINO", "guclu", 88), ("MC", "MONACO", "guclu", 100),
    ("VA", "VATICANO", "guclu", 88),
    # ---- birçok ülkede ortak birimler
    ("XX", "DOLLARS", "guclu", 88), ("XX", "DOLLAR", "tam", 0), ("XX", "CENTS", "tam", 0), ("XX", "CENT", "tam", 0),
    ("XX", "ONECENT", "guclu", 88), ("XX", "FIVECENTS", "guclu", 88),
]
# v1: "tam" aramada rakama yapışık biçimler de sayılır ("20CENT", "1EURO", "CANADA1946"); OCR'ın rakam yerine okuduğu
# I / O / S baştaysa rakam sayılır ("IEURO", "5OCENT", "SCENT").
YAPISIK = re.compile(r"^[0-9IOS]{0,3}([A-Z]{4,9}?)[0-9]{0,4}$")
# v1: iki kısa unvan birlikte görülürse kanıt (tek başlarına sayılmaz)
UNVAN_CIFTLERI = [("FID", "DEF"), ("BRITT", "REX"), ("BRITT", "REG"), ("BRITT", "OMN"), ("REG", "FD")]

TABLOLAR = {"v0": TABLO_V0, "v1": TABLO_V1}
TABLO = TABLO_V0  # geriye dönük ad

AVRO_ULKELERI = {"DE", "FR", "IT", "ES", "NL", "BE", "AT", "PT", "IE", "FI", "EE", "LV", "LT", "SI", "SK", "HR", "MT",
                 "CY", "LU", "AD", "SM", "MC", "VA", "BG", "GR"}
ORTAK = {"XX", "EU", "UKM", "GB"}          # ülkeyi (GB dışında) tek başına belirlemeyen sahipler

YIL = re.compile(r"(?<!\d)(1[89]\d\d|20[0-3]\d)(?!\d)")

SAYI = {"ONE": 1, "TWO": 2, "THREE": 3, "FIVE": 5, "SIX": 6, "TEN": 10, "TWENTY": 20, "TWENTYFIVE": 25, "FIFTY": 50,
        "HALF": 0.5}
# (kalıp, birim, sabit değer ya da None → gruptan okunur)
DEGER_KALIPLARI = [
    (r"QUARTER\s*DOLLAR", "dollar", 0.25), (r"HALF\s*DOLLAR", "dollar", 0.5), (r"ONE\s*DIME", "cent", 10),
    (r"HALF\s*CROWN", "crown", 0.5), (r"HALF\s*PENNY", "penny", 0.5), (r"THREE\s*PENCE", "pence", 3),
    (r"SIX\s*PENCE", "pence", 6), (r"FARTHING", "penny", 0.25), (r"FLORIN", "florin", 1),
    (r"(\d{1,3})\s*EURO\s*CENT", "euro_cent", None), (r"(\d{1,3})\s*EURO(?!\s*CENT)", "euro", None),
    (r"(ONE|TWO|FIVE|TEN|TWENTY|TWENTY\s*FIVE|FIFTY)\s*(?:NEW\s*)?(?:PENCE|PENNY)", "pence", None),
    (r"(ONE|TWO|FIVE)\s*POUNDS?", "pound", None), (r"(ONE|TWO)\s*SHILLINGS?", "shilling", None),
    (r"(ONE|TWO|FIVE|TEN|TWENTY|TWENTY\s*FIVE|FIFTY)\s*CENTS?", "cent", None),
    (r"(ONE|TWO|FIVE)\s*DOLLARS?", "dollar", None),
    (r"(\d{1,3})\s*CENTS?", "cent", None), (r"(\d{1,3})\s*(?:NEW\s*)?PENCE", "pence", None),
    (r"(\d{1,4})\s*DOLLARS?", "dollar", None), (r"(\d{1,3})\s*CENTIMES", "centime", None),
    (r"(\d{1,3})\s*FRANCS?", "franc", None), (r"(\d{1,4})\s*LIRE", "lira_it", None),
    (r"(\d{1,3})\s*PESETAS", "peseta", None), (r"(\d{1,3})\s*PFENNIG", "pfennig", None),
    (r"(\d{1,2})\s*SHILLINGS?", "shilling", None), (r"CROWN", "crown", 1),
]
GECERLI = {"euro": {1, 2}, "euro_cent": {1, 2, 5, 10, 20, 50}, "cent": {1, 2, 5, 10, 20, 25, 50},
           "pence": {1, 2, 3, 5, 6, 10, 20, 25, 50}, "pound": {1, 2, 5}, "dollar": {0.25, 0.5, 1, 2, 5},
           "shilling": {1, 2}}


def _okumalar(kayit):
    """olc.py satırı → [(geçiş adı, [(metin, güven, yükseklik)])]"""
    return [(k, kayit.get(k) or []) for k in ("flat", "polar", "polar180")]


def birlestir(*kayitlar):
    """İki yüzün (ya da bölünmüş çift görselin iki yarısının) okumalarını tek kayıtta toplar."""
    out = {"flat": [], "polar": [], "polar180": []}
    for k in kayitlar:
        for g in out:
            out[g] += k.get(g) or []
    return out


def _tam_bicimler(tokens, yapisik):
    """Tam sözcük aramasında kullanılacak küme: sözcükler + (v1) rakamı atılmış biçimleri."""
    if not yapisik:
        return set(tokens)
    out = set(tokens)
    for t in tokens:
        m = YAPISIK.match(t)
        if m:
            out.add(m.group(1))
        out.add(re.sub(r"^\d+|\d+$", "", t))
    out.discard("")
    return out


def karar_dunya(kayit, yil_tek_basina=False, surum="v0"):
    """kayit: olc.py çıktı satırı (flat / polar / polar180). Döner: karar sözlüğü."""
    tablo = TABLOLAR[surum]
    v1 = surum != "v0"
    gecisler = _okumalar(kayit)
    parcalar = [normal(m[0]) for _k, ms in gecisler for m in ms]
    tokens = {t for p in parcalar for t in p.split()}
    tam = _tam_bicimler(tokens, v1)
    bitisik = "".join(p.replace(" ", "") for p in parcalar)
    kanit = []
    for ulke, kw, tur, esik in tablo:
        if tur == "guclu":
            if esik >= 100:
                if kw in bitisik:
                    kanit.append((ulke, kw, tur, 100))
            elif len(bitisik) >= len(kw) - 1:
                sc = _partial(kw, bitisik)
                if sc >= esik:
                    kanit.append((ulke, kw, tur, int(sc)))
        elif kw in tam:
            kanit.append((ulke, kw, tur, 100))
    if v1:
        for a, b in UNVAN_CIFTLERI:
            if a in tokens and b in tokens:
                kanit.append(("UKM", a + "+" + b, "cift", 100))
    # yıl: geçiş başına
    gecis_yillari = []
    for _k, ms in gecisler:
        gecis_yillari.append([int(y) for y in YIL.findall(" ".join(normal(m[0]) for m in ms))])
    tum_yillar = [y for g in gecis_yillari for y in g]
    sayac = {}
    for g in gecis_yillari:
        for y in set(g):
            sayac[y] = sayac.get(y, 0) + 1
    yil_iki = max((y for y, n in sayac.items() if n >= 2), key=lambda y: sayac[y], default=None)
    sozcuk_var = bool(kanit)
    modern = sozcuk_var or (yil_tek_basina and yil_iki is not None)
    # ---- ülke
    sahipler = {k[0] for k in kanit}
    sayim = {}
    for u, kw, _t, _s in kanit:
        sayim.setdefault(u, set()).add(kw)
    ulke, aile = None, None
    if v1:
        ozel = {u: ws for u, ws in sayim.items() if u not in ORTAK}
        if ozel:
            sira = [t[0] for t in tablo]
            ulke = max(ozel, key=lambda u: (len(ozel[u]), -sira.index(u)))
        elif "GB" in sahipler:
            ulke = "GB"
        if ulke in AVRO_ULKELERI and "EU" in sahipler:
            aile = "avro"
        elif ulke is None and modern:
            aile = ("ingiliz_taci" if "UKM" in sahipler else "avro" if "EU" in sahipler
                    else "dolar_sent" if "XX" in sahipler else None)
    else:
        ozel = {u: ws for u, ws in sayim.items() if u not in {"XX", "EU"}}
        if ozel:
            for c in ("CA", "AU", "NZ"):
                if c in ozel and set(ozel) <= {"GB", c}:
                    ulke = c
            if ulke is None:
                sira = [t[0] for t in tablo]
                ulke = max(ozel, key=lambda u: (len(ozel[u]), -sira.index(u)))
        if ulke is None and modern:
            aile = "avro" if "EU" in sahipler else ("dolar_sent" if "XX" in sahipler else None)
        elif ulke in AVRO_ULKELERI and "EU" in sahipler:
            aile = "avro"
    # ---- değer + birim
    tum = " ".join(parcalar)
    if v1:  # rakama yapışık birimleri ayır: "20CENT" → "20 CENT", "1EURO" → "1 EURO"
        tum = re.sub(r"(?<![A-Z0-9])(\d{1,3})(EURO|CENT|CENTS|PENCE|DOLLAR|DOLLARS)(?![A-Z])", r"\1 \2", tum)
    birim, deger = None, None
    for kalip, b, sabit in DEGER_KALIPLARI:
        m = re.search(r"(?<![A-Z0-9])" + kalip, tum)
        if not m:
            continue
        v = sabit
        if v is None:
            g = re.sub(r"\s+", "", m.group(1))
            v = int(g) if g.isdigit() else SAYI.get(g)
        if v is None or (b in GECERLI and v not in GECERLI[b]):
            continue
        birim, deger = b, v
        break
    # yıl (ek bilgi): `yil` = en az iki okumada görülen (AI12 v2 ile aynı koşul); `yil_tek` = tek okumada görülen ilk yıl
    yil_tek = tum_yillar[0] if tum_yillar else None
    return {"modern": bool(modern), "ulke": ulke if modern else None, "aile": aile if modern else None,
            "kanit": kanit, "yil_iki_okuma": yil_iki, "yil": yil_iki if modern else None,
            "yil_tek": yil_tek if modern else None,
            "birim": birim if modern else None, "deger": deger if modern else None}


# ------------------------------------------------------------------------------------------------ v2 (canlı sürüm)
# Kısa ülke işaretleri: tek başlarına HİÇBİR şey açmaz; yalnız aynı yüzde iki okumada görülen 1999–2030 yılıyla birlikte.
ISARET = {"BE": "BE", "FI": "FI", "RF": "FR", "IR": "IT", "RI": "IT", "ELRE": "IE", "EBPO": "BG", "ESTI": "EE"}
ISARET_YIL = (1999, 2030)
# Yalın yıl: okunan ham parça (boşlukla ayrılmış) yalnız dört haneli yıldan oluşur (başta / sonda en çok birer yabancı işaret)
YALIN_YIL = re.compile(r"\D?(1[89]\d\d|20[0-3]\d)\D?")
AILE_ADI = {"avro": "euro", "dolar_sent": "dollar_cent", "ingiliz_taci": "british_crown"}   # yanıt sözleşmesindeki adlar


def _yalin_yil(kayit):
    """Bir yüzün okumalarında en az iki geçişte görülen yalın yıl (en sık görülen; eşitlikte ilk okunan) ya da None."""
    sayac, sira = {}, []
    for _k, ms in _okumalar(kayit):
        bu = []
        for m in ms:
            for parca in str(m[0]).split():
                e = YALIN_YIL.fullmatch(parca)
                if e and int(e.group(1)) not in bu:
                    bu.append(int(e.group(1)))
        for y in bu:
            sayac[y] = sayac.get(y, 0) + 1
            if y not in sira:
                sira.append(y)
    aday = [y for y in sira if sayac[y] >= 2]
    return max(aday, key=lambda y: (sayac[y], -sira.index(y))) if aday else None


def karar_dunya_v2(yuzler):
    """yuzler: bir ya da iki yüzün okuma kaydı ([{'flat', 'polar', 'polar180'}, …]; None'lar atlanır).

    Döner: {'duzey': 'adli' | 'olasi' | None, 'ulke', 'aile', 'birim', 'deger', 'yil', 'kanit': [anahtar sözcükler]}
      adli  = ülke ya da para ailesi yazıyla (v1) ya da yıl + işaretle belirlendi
      olasi = yalnız yalın yıl (ülkesiz): "güncel bir madeni para olabilir"
    Sözcük kanıtı iki yüzün metni birleştirilerek aranır (ülke adı bir yüzde, birim öbür yüzde olabilir);
    yıla dayanan iki koşul ise YÜZ BAŞINA aranır (ölçülen birim tek görseldi).
    """
    yuzler = [y for y in yuzler if y]
    bos = {"duzey": None, "ulke": None, "aile": None, "birim": None, "deger": None, "yil": None, "kanit": []}
    if not yuzler:
        return bos
    d = karar_dunya(birlestir(*yuzler) if len(yuzler) > 1 else yuzler[0], surum="v1")
    isaret_ulkeleri, isaret_yili, isaretler, yalin = set(), None, [], None
    for y in yuzler:
        dy = d if len(yuzler) == 1 else karar_dunya(y, surum="v1")
        tokens = {t for _k, ms in _okumalar(y) for m in ms for t in normal(m[0]).split()}
        bu = sorted(t for t in tokens if t in ISARET)
        yi = dy["yil_iki_okuma"]
        if bu and yi is not None and ISARET_YIL[0] <= yi <= ISARET_YIL[1]:
            isaret_ulkeleri |= {ISARET[t] for t in bu}
            isaretler += [t for t in bu if t not in isaretler]
            isaret_yili = isaret_yili or yi
        if yalin is None:
            yalin = _yalin_yil(y)
    sozcukler = sorted({k[1] for k in d["kanit"]})
    if d["modern"] or isaret_ulkeleri:
        ulke = d["ulke"] or (next(iter(isaret_ulkeleri)) if len(isaret_ulkeleri) == 1 else None)
        aile = d["aile"] or ("avro" if (isaret_ulkeleri and not d["modern"]) else None)
        return {"duzey": "adli", "ulke": ulke, "aile": aile, "birim": d["birim"], "deger": d["deger"],
                "yil": d["yil"] if d["modern"] else isaret_yili,
                "kanit": sozcukler + [t + "+YIL" for t in isaretler]}
    if yalin is not None:
        return dict(bos, duzey="olasi", yil=yalin, kanit=["YALIN_YIL"])
    return bos


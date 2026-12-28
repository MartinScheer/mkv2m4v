# mkvs2m4v

Rýchly a bezpečný Bash nástroj na dávkovú konverziu `.mkv` súborov do formátu `.m4v` (MP4 kontajner) s dôrazom na **maximálne využitie grafickej karty (VA-API)** a **minimálnu záťaž procesora**.

## Kľúčové vlastnosti

* **100 % GPU pipeline (VA-API):** Automaticky deteguje hardvérovú akceleráciu (`/dev/dri/renderD*`), otestuje ju a vykoná dekódovanie aj enkódovanie (H.264) priamo v GPU. Ak VA-API nie je dostupné, bezpečne prepne na CPU (`libx264`).
* **Automatická detekcia 10-bit videa:** Pri 8-bitových videách nepoužíva žiadne video filtre (čistý hardvérový priechod). Pri 10-bitových zdrojoch (napr. HEVC Main 10) automaticky zapne hardvérovú konverziu na 8-bit (`scale_vaapi=format=nv12`).
* **Inteligentné spracovanie zvuku:** Kompatibilné stopy (`AAC`, `AC3`, `E-AC3`) iba skopíruje bez prepočítavania (`-c:a copy` s nulovou záťažou CPU). Ostatné formáty (napr. `DTS`, `FLAC`) skonvertuje do AAC 192 kbps.
* **Bezpečný atomický zápis:** Kóduje najprv do dočasného súboru a na cieľový názov ho presunie až po 100 % úspešnom dokončení. Už existujúce súbory neprepíše, pokiaľ to nepovolíte prepínačom `-f`.
* **Odolnosť pri prerušení:** Pri stlačení `Ctrl+C` automaticky vymaže rozpracovaný dočasný súbor. Chyba pri jednom súbore nezastaví spracovanie zvyšku priečinka.

---

## Požiadavky (Závislosti)

Skript vyžaduje nainštalované nástroje `ffmpeg`, `ffprobe` a `jq`:

```bash
# Ubuntu / Debian
sudo apt update && sudo apt install ffmpeg jq
```

Pre hardvérovú akceleráciu na Intel/AMD GPU musia byť v systéme nainštalované príslušné VA-API ovládače (napr. `intel-media-va-driver` alebo `mesa-va-drivers`).

---

## Inštalácia

1. Uložte skript napríklad ako `~/.local/bin/mkvs2m4v.sh`.
2. Načítajte ho do svojho shellu pridaním nasledujúceho riadku do súboru `~/.bashrc` (alebo `~/.zshrc`):

```bash
source ~/.local/bin/mkvs2m4v.sh
```

3. Aktivujte zmeny v aktuálnom termináli:

```bash
source ~/.bashrc
```

---

## Použitie

```bash
mkvs2m4v [prepínače] [súbory_alebo_priečinky...]
```

### Dostupné prepínače

| Prepínač | Popis | Predvolená hodnota |
| :--- | :--- | :--- |
| `-a <spec>` | Výber audio stôp: `auto` (prvá stopa), `-` (žiadna), alebo indexy (napr. `1,2`) | `auto` |
| `-s <spec>` | Výber titulkov: `auto` (prvé titulky), `-` (žiadne), alebo indexy (napr. `4,5`) | `auto` |
| `-q <0-51>` | Kvalita obrazu QP (pre VA-API) alebo CRF (pre CPU). Menšie číslo = vyššia kvalita | `22` |
| `-m <režim>` | Režim enkódovania: `auto`, `vaapi` (vynútiť GPU) alebo `cpu` (vynútiť CPU) | `auto` |
| `-d <cesta>` | Konkrétna cesta k VA-API zariadeniu (napr. `/dev/dri/renderD128`) | *autodetekcia* |
| `-f` | Prepísať už existujúce výstupné `.m4v` súbory | *vypnuté* |
| `-h`, `--help` | Zobraziť nápovedu | - |

### Príklady

* **Konverzia všetkých `.mkv` v aktuálnom priečinku** (prvé audio, prvé titulky, kvalita 22):
  ```bash
  mkvs2m4v
  ```
* **Konverzia konkrétneho priečinka s prepísaním existujúcich súborov:**
  ```bash
  mkvs2m4v -f /media/disk/Filmy/
  ```
* **Výber konkrétnych stôp a vyššej kvality** (audio stopy 1 a 2, bez titulkov, QP 20):
  ```bash
  mkvs2m4v -a 1,2 -s - -q 20 video.mkv
  ```
* **Vynútenie enkódovania cez procesor (CPU):**
  ```bash
  mkvs2m4v -m cpu -q 19 video.mkv
  ```
* **Spätná kompatibilita (pôvodný pozičný zápis):**
  ```bash
  mkvs2m4v auto - 20
  ```

---

## Poznámka k titulkom
Kontajner M4V/MP4 podporuje iba textové titulky (`mov_text`, napr. zo zdrojov SRT/ASS). Ak sa pokúsite previesť obrázkové titulky (Blu-ray PGS, DVD VobSub), skript na to upozorní a daný súbor preskočí, aby nedošlo k pádu FFmpeg.

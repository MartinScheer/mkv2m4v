#!/usr/bin/env bash

mkvs2m4v() {
  # --- 1. KONTROLA ZÁVISLOSTÍ A MOŽNOSTÍ FFMPEG ---
  local cmd
  for cmd in ffmpeg ffprobe jq; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "Chyba: Chýba potrebný príkaz '$cmd'." >&2
      return 1
    fi
  done

  local encoders filters muxers
  encoders=$(ffmpeg -hide_banner -encoders 2>/dev/null)
  filters=$(ffmpeg -hide_banner -filters 2>/dev/null)
  muxers=$(ffmpeg -hide_banner -muxers 2>/dev/null)

  local has_vaapi_enc=0 has_vaapi_scale=0 has_x264=0 has_mov_text=0 has_mp4=0
  grep -qE '\bh264_vaapi\b' <<< "$encoders" && has_vaapi_enc=1
  grep -qE '\bscale_vaapi\b' <<< "$filters" && has_vaapi_scale=1
  grep -qE '\blibx264\b' <<< "$encoders" && has_x264=1
  grep -qE '\bmov_text\b' <<< "$encoders" && has_mov_text=1
  grep -qE '\bmp4\b' <<< "$muxers" && has_mp4=1

  if (( ! has_mp4 )); then
    echo "Chyba: Vaša verzia FFmpeg nepodporuje výstupný kontajner MP4/M4V." >&2
    return 1
  fi

  # --- 2. PARSOVANIE ARGUMENTOV ---
  local audio_arg="auto"
  local subtitle_arg="auto"
  local qp="22"
  local hw_mode="auto"     # auto | vaapi | cpu
  local vaapi_dev=""       # napr. /dev/dri/renderD128
  local overwrite=0        # 0 = bezpečný režim (neprepisovať), 1 = prepísať (-f)
  local -a targets=()

  _mkvs2m4v_help() {
    cat <<'EOF'
Použitie:
  mkvs2m4v [prepínače] [súbory_alebo_priečinky...]
  mkvs2m4v [audio_indexy|auto|-] [subtitle_indexy|auto|-] [qp]   (spätná kompatibilita)

Prepínače:
  -a <spec>   Audio stopy: 'auto' (prvá), '-' (žiadna), alebo indexy (napr. '1,2')
  -s <spec>   Titulky: 'auto' (prvé), '-' (žiadne), alebo indexy (napr. '4,5')
  -q <0-51>   Kvalita QP/CRF (predvolene: 22; menšie = lepšia kvalita)
  -m <režim>  Režim enkódovania: 'auto' (predvolene), 'vaapi', alebo 'cpu'
  -d <cesta>  Cesta k VA-API zariadeniu (predvolene: autodetekcia /dev/dri/renderD*)
  -f          Prepísať už existujúce výstupné .m4v súbory
  -h          Zobraziť túto nápovedu
EOF
  }

  # Ak prvý argument nezačína pomlčkou (a nie je to samotné '-' pre audio),
  # skontrolujeme, či nejde o pôvodný 3-argumentový pozičný zápis.
  if [[ $# -gt 0 && "$1" != -* && "$1" != "-" && ! -e "$1" ]]; then
    if [[ "$1" == "auto" || "$1" =~ ^(0|[1-9][0-9]*)(,(0|[1-9][0-9]*))*$ ]]; then
      audio_arg="$1"
      shift
      if [[ $# -gt 0 && ! -e "$1" ]]; then subtitle_arg="$1"; shift; fi
      if [[ $# -gt 0 && ! -e "$1" && "$1" =~ ^[0-9]+$ ]]; then qp="$1"; shift; fi
    fi
  fi

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -a) audio_arg="$2"; shift 2 ;;
      -s) subtitle_arg="$2"; shift 2 ;;
      -q) qp="$2"; shift 2 ;;
      -m) hw_mode="$2"; shift 2 ;;
      -d) vaapi_dev="$2"; shift 2 ;;
      -f) overwrite=1; shift ;;
      -h|--help) _mkvs2m4v_help; return 0 ;;
      --) shift; targets+=("$@"); break ;;
      -*)
        if [[ "$1" == "-" ]]; then
          audio_arg="-"; shift
        else
          echo "Neznámy prepínač: $1" >&2; _mkvs2m4v_help; return 2
        fi
        ;;
      *) targets+=("$1"); shift ;;
    esac
  done

  # Validácia vstupných parametrov
  if [[ ! "$qp" =~ ^(0|[1-9][0-9]*)$ ]] || (( 10#$qp > 51 )); then
    echo "Chyba: QP/CRF musí byť celé číslo od 0 do 51." >&2; return 2
  fi
  if [[ "$audio_arg" != "auto" && "$audio_arg" != "-" && ! "$audio_arg" =~ ^(0|[1-9][0-9]*)(,(0|[1-9][0-9]*))*$ ]]; then
    echo "Chyba: Neplatný formát audio indexov ('$audio_arg')." >&2; return 2
  fi
  if [[ "$subtitle_arg" != "auto" && "$subtitle_arg" != "-" && ! "$subtitle_arg" =~ ^(0|[1-9][0-9]*)(,(0|[1-9][0-9]*))*$ ]]; then
    echo "Chyba: Neplatný formát titulkových indexov ('$subtitle_arg')." >&2; return 2
  fi
  if [[ "$hw_mode" != "auto" && "$hw_mode" != "vaapi" && "$hw_mode" != "cpu" ]]; then
    echo "Chyba: Režim (-m) musí byť 'auto', 'vaapi' alebo 'cpu'." >&2; return 2
  fi

  # --- 3. AUTODETEKCIA HARDVÉROVEJ AKCELERÁCIE ---
  local active_backend="cpu"
  if [[ "$hw_mode" == "auto" || "$hw_mode" == "vaapi" ]]; then
    if [[ -z "$vaapi_dev" ]]; then
      local dev
      for dev in /dev/dri/renderD*; do
        if [[ -r "$dev" && -w "$dev" ]]; then
          vaapi_dev="$dev"
          break
        fi
      done
    fi

    if [[ -n "$vaapi_dev" && -c "$vaapi_dev" && $has_vaapi_enc -eq 1 ]]; then
      if ffmpeg -hide_banner -loglevel error -init_hw_device "vaapi=va:$vaapi_dev" -f lavfi -i nullsrc=s=64x64:d=0.1 -f null - 2>/dev/null; then
        active_backend="vaapi"
      fi
    fi

    if [[ "$active_backend" != "vaapi" ]]; then
      if [[ "$hw_mode" == "vaapi" ]]; then
        echo "Chyba: Vynútený režim VA-API zlyhal (zariadenie '$vaapi_dev' nedostupné alebo chýba h264_vaapi)." >&2
        return 1
      fi
      echo "Upozornenie: VA-API nie je dostupné, prepínam na CPU enkóder (libx264)." >&2
    fi
  fi

  if [[ "$active_backend" == "cpu" && $has_x264 -eq 0 ]]; then
    echo "Chyba: Nie je dostupný ani VA-API ani CPU enkóder libx264." >&2
    return 1
  fi

  # --- 4. ROBUSTNÝ ZBER A ZORADENIE VSTUPNÝCH SÚBOROV ---
  local -a files=()
  [[ ${#targets[@]} -eq 0 ]] && targets=(".")

  local target f
  for target in "${targets[@]}"; do
    if [[ -d "$target" ]]; then
      while IFS= read -r -d '' f; do
        files+=("$f")
      done < <(find "$target" -maxdepth 1 -type f \( -iname '*.mkv' \) -print0 | sort -z)
    elif [[ -f "$target" ]]; then
      files+=("$target")
    else
      echo "Upozornenie: Cieľ '$target' neexistuje, preskakujem." >&2
    fi
  done

  if [[ ${#files[@]} -eq 0 ]]; then
    echo "Nenašli sa žiadne .mkv súbory na spracovanie." >&2
    return 1
  fi

  # --- 5. SPRACOVANIE SÚBOROV A ČISTENIE DOČASNÝCH SÚBOROV ---
  local current_tmp=""
  local interrupted=0

  # shellcheck disable=SC2317
  _mkvs2m4v_cleanup() {
    interrupted=1
    if [[ -n "$current_tmp" && -f "$current_tmp" ]]; then
      rm -f -- "$current_tmp"
      printf '\nPrerušené: Dočasný súbor %q bol odstránený.\n' "$current_tmp" >&2
    fi
  }
  trap '_mkvs2m4v_cleanup' INT TERM

  trap '_mkvs2m4v_cleanup' INT TERM

  local ok_count=0 skip_count=0 fail_count=0
  local input output probe idx stype scodec pix_fmt
  local -A s_type s_codec s_pix
  local -a audio_list sub_list maps hw_in_opts vf_opts v_enc_opts audio_opts sub_opts

  echo "Štartujem prevod (${#files[@]} súborov) | Enkóder: ${active_backend^^} ${vaapi_dev:+($vaapi_dev)} | Kvalita: $qp"

  for input in "${files[@]}"; do
    [[ $interrupted -eq 1 ]] && break

    output="${input%.*}.m4v"
    echo "----------------------------------------------------"
    echo "Súbor: $input -> $output"

    if [[ -e "$output" && $overwrite -eq 0 ]]; then
      echo "  [PRESKOČENÉ] Výstupný súbor už existuje (použite -f pre prepísanie)."
      ((skip_count++))
      continue
    fi

    if ! probe=$(ffprobe -v error -show_entries stream=index,codec_type,codec_name,pix_fmt -of json "$input"); then
      echo "  [CHYBA] Nepodarilo sa prečítať metadáta súboru." >&2
      ((fail_count++))
      continue
    fi

    s_type=(); s_codec=(); s_pix=()
    audio_list=(); sub_list=()
    local first_video=""

    while IFS=$'\t' read -r idx stype scodec pix_fmt; do
      [[ -z "$idx" ]] && continue
      s_type["$idx"]="$stype"
      s_codec["$idx"]="$scodec"
      s_pix["$idx"]="$pix_fmt"
      if [[ "$stype" == "video" && -z "$first_video" ]]; then
        first_video="$idx"
      elif [[ "$stype" == "audio" ]]; then
        audio_list+=("$idx")
      elif [[ "$stype" == "subtitle" ]]; then
        sub_list+=("$idx")
      fi
    done < <(jq -r '.streams[]? | [.index, .codec_type, .codec_name, (.pix_fmt // "")] | @tsv' <<< "$probe")

    if [[ -z "$first_video" ]]; then
      echo "  [CHYBA] Súbor neobsahuje žiadnu video stopu." >&2
      ((fail_count++))
      continue
    fi

    maps=(-map "0:$first_video")
    hw_in_opts=(); vf_opts=(); v_enc_opts=(); audio_opts=(); sub_opts=()
    local file_valid=1

    # Nastavenie videa (VA-API vs CPU + 10-bit detekcia)
    local v_pix="${s_pix[$first_video]}"
    if [[ "$active_backend" == "vaapi" ]]; then
      hw_in_opts=(-threads 1 -hwaccel vaapi -hwaccel_device "$vaapi_dev" -hwaccel_output_format vaapi -extra_hw_frames 64)
      v_enc_opts=(-c:v h264_vaapi -qp "$qp")
      if [[ "$v_pix" == *10* ]]; then
        if (( has_vaapi_scale )); then
          echo "  -> Video ($v_pix): 10-bit, zapínam GPU prevod na 8-bit (nv12)"
          vf_opts=(-vf 'scale_vaapi=format=nv12')
        else
          echo "  [CHYBA] 10-bit video vyžaduje filter 'scale_vaapi', ktorý FFmpeg nemá." >&2
          file_valid=0
        fi
      else
        echo "  -> Video ($v_pix): 8-bit, priamy GPU prenos"
      fi
    else
      v_enc_opts=(-c:v libx264 -crf "$qp" -preset medium -pix_fmt yuv420p)
      echo "  -> Video ($v_pix): CPU enkódovanie (libx264, 8-bit yuv420p)"
    fi

    # Výber a kontrola audio stôp
    local -a sel_audio=()
    if [[ "$audio_arg" == "auto" ]]; then
      [[ ${#audio_list[@]} -gt 0 ]] && sel_audio=("${audio_list[0]}")
    elif [[ "$audio_arg" != "-" ]]; then
      IFS=',' read -r -a sel_audio <<< "$audio_arg"
    fi

    local out_a=0
    for idx in "${sel_audio[@]}"; do
      if [[ "${s_type[$idx]}" != "audio" ]]; then
        echo "  [CHYBA] Audio stopa #$idx neexistuje." >&2
        file_valid=0; break
      fi
      maps+=(-map "0:$idx")
      local acodec="${s_codec[$idx]}"
      case "$acodec" in
        aac|ac3|eac3)
          echo "  -> Audio #$idx ($acodec): kopírujem (copy)"
          audio_opts+=("-c:a:${out_a}" copy)
          ;;
        *)
          echo "  -> Audio #$idx ($acodec): konvertujem na AAC 192k"
          audio_opts+=("-c:a:${out_a}" aac "-b:a:${out_a}" 192k)
          ;;
      esac
      ((out_a++))
    done
    (( ! file_valid )) && { ((fail_count++)); continue; }

    # Výber a kontrola titulkov
    local -a sel_subs=()
    if [[ "$subtitle_arg" == "auto" ]]; then
      [[ ${#sub_list[@]} -gt 0 ]] && sel_subs=("${sub_list[0]}")
    elif [[ "$subtitle_arg" != "-" ]]; then
      IFS=',' read -r -a sel_subs <<< "$subtitle_arg"
    fi

    if [[ ${#sel_subs[@]} -gt 0 ]]; then
      if (( ! has_mov_text )); then
        echo "  [CHYBA] FFmpeg nepodporuje titulkový enkóder 'mov_text'." >&2
        ((fail_count++)); continue
      fi
      for idx in "${sel_subs[@]}"; do
        if [[ "${s_type[$idx]}" != "subtitle" ]]; then
          echo "  [CHYBA] Titulková stopa #$idx neexistuje." >&2
          file_valid=0; break
        fi
        local scodec="${s_codec[$idx]}"
        case "$scodec" in
          hdmv_pgs_subtitle|dvd_subtitle|dvb_subtitle|xsub)
            echo "  [CHYBA] Titulky #$idx sú obrázkové ($scodec), nepodporované v MP4/M4V." >&2
            file_valid=0; break
            ;;
        esac
        maps+=(-map "0:$idx")
      done
      sub_opts=(-c:s mov_text)
    fi
    (( ! file_valid )) && { ((fail_count++)); continue; }

    # Bezpečný zápis do dočasného súboru v rovnakom priečinku
    current_tmp="${output}.tmp.$$.m4v"
    rm -f -- "$current_tmp"

    if ffmpeg -hide_banner -loglevel warning -stats -n \
      "${hw_in_opts[@]}" \
      -i "$input" \
      "${maps[@]}" \
      "${vf_opts[@]}" \
      "${v_enc_opts[@]}" \
      "${audio_opts[@]}" \
      "${sub_opts[@]}" \
      -movflags +faststart \
      -f mp4 \
      "$current_tmp"; then

      if mv -f -- "$current_tmp" "$output"; then
        current_tmp=""
        echo "  [OK] Úspešne uložené: $output"
        ((ok_count++))
      else
        echo "  [CHYBA] Nepodarilo sa presunúť dočasný súbor na cieľové miesto." >&2
        rm -f -- "$current_tmp"
        current_tmp=""
        ((fail_count++))
      fi
    else
      rm -f -- "$current_tmp"
      current_tmp=""
      if [[ $interrupted -eq 0 ]]; then
        echo "  [CHYBA] Konverzia súboru zlyhala, pokračujem ďalším súborom." >&2
        ((fail_count++))
      fi
    fi
  done

  trap - INT TERM
  echo "===================================================="
  echo "Súhrn: Úspešné: $ok_count | Preskočené: $skip_count | Chyby: $fail_count"

  (( interrupted || fail_count > 0 )) && return 1
  return 0
}


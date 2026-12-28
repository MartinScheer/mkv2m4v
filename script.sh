mkvs2m4v() {
  # 1. Overenie potrebných nástrojov v systéme
  local cmd
  for cmd in ffmpeg ffprobe jq; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "Chýba príkaz: $cmd"
      return 1
    fi
  done

  # 2. Načítanie a predvolené hodnoty argumentov:
  # $1 = indexy zvuku (predvolene 'auto' = prvá audio stopa, '-' = bez zvuku)
  # $2 = indexy titulkov (predvolene 'auto' = prvá titulková stopa, '-' = bez titulkov)
  # $3 = QP kvalita (predvolene 22; menšie číslo = vyššia kvalita/väčší súbor)
  local audio_arg="${1:-auto}"
  local subtitle_arg="${2:-auto}"
  local qp="${3:-22}"

  if [[ $# -gt 3 ]]; then
    echo 'Použitie: mkvs2m4v [audio_indexy|auto|-] [subtitle_indexy|auto|-] [qp]'
    return 2
  fi

  # Kontrola rozsahu QP (0 až 51)
  if [[ ! "$qp" =~ ^(0|[1-9][0-9]*)$ ]] || (( 10#$qp > 51 )); then
    echo "QP musí byť celé číslo od 0 do 51."
    return 2
  fi

  # Kontrola formátu zadaných indexov pre zvuk a titulky
  if [[ "$audio_arg" != "auto" && "$audio_arg" != "-" &&
        ! "$audio_arg" =~ ^(0|[1-9][0-9]*)(,(0|[1-9][0-9]*))*$ ]]; then
    echo 'Audio indexy zadaj napr. ako 0,2,4, alebo použi auto či -.'
    return 2
  fi

  if [[ "$subtitle_arg" != "auto" && "$subtitle_arg" != "-" &&
        ! "$subtitle_arg" =~ ^(0|[1-9][0-9]*)(,(0|[1-9][0-9]*))*$ ]]; then
    echo 'Indexy titulkov zadaj napr. ako 5,7, alebo použi auto či -.'
    return 2
  fi

  # 3. Vyhľadanie všetkých .mkv súborov v aktuálnom priečinku
  local files=( *.mkv )
  if [[ ! -f "${files[0]}" ]]; then
    echo "V aktuálnom priečinku sa nenašli súbory .mkv."
    return 1
  fi

  local input output probe index stream_type codec_name audio_codec pix_fmt
  local -a indices maps audio_opts vf_opts

  # 4. Hlavný cyklus cez všetky nájdené MKV súbory
  for input in "${files[@]}"; do
    output="${input%.mkv}.m4v"
    echo "===================================================="
    echo "Spracúvam: $input -> $output"

    # Získanie metadát (vrátane pix_fmt pre zistenie 8-bit vs 10-bit)
    probe=$(ffprobe -v error \
      -show_entries stream=index,codec_type,codec_name,pix_fmt \
      -of json "$input") || return 1

    # Prvá video stopa sa vyberie vždy
    maps=(-map 0:v:0)
    audio_opts=()
    vf_opts=()

    # --- DETEKCIA BITOVEJ HĹBKY VIDEA ---
    pix_fmt=$(jq -r '[.streams[]? | select(.codec_type == "video") | .pix_fmt][0] // empty' <<< "$probe")

    # Ak pixel format obsahuje '10le', '10be' alebo 'p010' (10-bitové farby),
    # zapneme hardvérový prevod na 8-bit (nv12) priamo v GPU.
    if [[ "$pix_fmt" == *10* ]]; then
      echo "  -> Video ($pix_fmt): detegovaný 10-bit, zapínam GPU prevod na 8-bit (nv12)"
      vf_opts=(-vf 'scale_vaapi=format=nv12')
    else
      echo "  -> Video ($pix_fmt): 8-bit, priamy GPU prenos bez filtrov"
    fi

    # --- SPRACOVANIE ZVUKU ---
    if [[ "$audio_arg" == "auto" ]]; then
      mapfile -t indices < <(
        jq -r '[.streams[]? | select(.codec_type == "audio") | .index][0] // empty' \
          <<< "$probe"
      )
    elif [[ "$audio_arg" == "-" ]]; then
      indices=()
    else
      IFS=',' read -r -a indices <<< "$audio_arg"
    fi

    local out_audio_idx=0
    for index in "${indices[@]}"; do
      stream_type=$(jq -r --arg i "$index" \
        '[.streams[]? | select((.index|tostring) == $i) | .codec_type][0] // empty' \
        <<< "$probe")

      audio_codec=$(jq -r --arg i "$index" \
        '[.streams[]? | select((.index|tostring) == $i) | .codec_name][0] // empty' \
        <<< "$probe")

      if [[ "$stream_type" != "audio" ]]; then
        echo "Stream $index v súbore '$input' neexistuje alebo nie je audio stopa."
        return 2
      fi

      maps+=(-map "0:$index")

      case "$audio_codec" in
        aac|ac3|eac3)
          echo "  -> Audio stopa #$index ($audio_codec): kopírujem bez konverzie"
          audio_opts+=(-c:a:$out_audio_idx copy)
          ;;
        *)
          echo "  -> Audio stopa #$index ($audio_codec): konvertujem na AAC 192k"
          audio_opts+=(-c:a:$out_audio_idx aac -b:a:$out_audio_idx 192k)
          ;;
      esac
      ((out_audio_idx++))
    done

    # --- SPRACOVANIE TITULKOV ---
    if [[ "$subtitle_arg" == "auto" ]]; then
      mapfile -t indices < <(
        jq -r '[.streams[]? | select(.codec_type == "subtitle") | .index][0] // empty' \
          <<< "$probe"
      )
    elif [[ "$subtitle_arg" == "-" ]]; then
      indices=()
    else
      IFS=',' read -r -a indices <<< "$subtitle_arg"
    fi

    for index in "${indices[@]}"; do
      stream_type=$(jq -r --arg i "$index" \
        '[.streams[]? | select((.index|tostring) == $i) | .codec_type][0] // empty' \
        <<< "$probe")

      codec_name=$(jq -r --arg i "$index" \
        '[.streams[]? | select((.index|tostring) == $i) | .codec_name][0] // empty' \
        <<< "$probe")

      if [[ "$stream_type" != "subtitle" ]]; then
        echo "Stream $index v súbore '$input' neexistuje alebo nie je titulková stopa."
        return 2
      fi

      case "$codec_name" in
        hdmv_pgs_subtitle|dvd_subtitle|dvb_subtitle|xsub)
          echo "Titulky streamu $index v '$input' sú obrazové ($codec_name); nedajú sa previesť na mov_text."
          return 2
          ;;
      esac

      maps+=(-map "0:$index")
    done

    # 5. Samotný prevod: 100 % GPU (dekódovanie aj enkódovanie)
    ffmpeg -hide_banner -loglevel warning -stats \
      -threads 1 \
      -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi \
      -extra_hw_frames 64 \
      -i "$input" \
      "${maps[@]}" \
      "${vf_opts[@]}" \
      -c:v h264_vaapi -qp "$qp" \
      "${audio_opts[@]}" \
      -c:s mov_text \
      -movflags +faststart \
      "$output" || return 1
  done

  echo "Hotovo!"
}
mkv2m4v() {
  if [[ $# -lt 2 || $# -gt 5 ]]; then
    echo 'Použitie: mkv2m4v vstup.mkv vystup.m4v [audio_indexy|auto|-] [subtitle_indexy|auto|-] [qp]'
    echo 'Príklad:  mkv2m4v "input.mkv" "output.m4v" "0,2" "5,7" 22'
    return 2
  fi

  local input="$1"
  local output="$2"
  local audio_arg="${3:-auto}"
  local subtitle_arg="${4:-auto}"
  local qp="${5:-22}"

  if [[ ! -f "$input" ]]; then
    echo "Vstupný súbor neexistuje: $input"
    return 1
  fi

  if ! command -v jq >/dev/null 2>&1; then
    echo "Chýba jq. Nainštaluj ho príkazom: sudo apt install jq"
    return 1
  fi

  # QP musí byť celé číslo v rozsahu 0–51.
  if [[ ! "$qp" =~ ^[0-9]+$ ]] || (( qp > 51 )); then
    echo "QP musí byť celé číslo od 0 do 51."
    return 2
  fi

  # Zistí typ a kodek každého streamu vo vstupnom súbore.
  local probe
  probe=$(ffprobe -v error \
    -show_entries stream=index,codec_type,codec_name \
    -of json "$input") || return 1

  local -a maps=(-map 0:v:0)
  local -a indices=()
  local index stream_type codec_name

  # Vyberie audio indexy: prvú audio stopu, zadané indexy alebo žiadne.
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

  # Overí vybrané audio streamy a pridá ich do FFmpeg mapovania.
  for index in "${indices[@]}"; do
    if [[ ! "$index" =~ ^[0-9]+$ ]]; then
      echo "Neplatný audio index: $index"
      return 2
    fi

    stream_type=$(jq -r --arg i "$index" \
      '[.streams[]? | select((.index|tostring) == $i) | .codec_type][0] // empty' \
      <<< "$probe")

    if [[ "$stream_type" != "audio" ]]; then
      echo "Stream $index neexistuje alebo nie je audio stopa."
      return 2
    fi

    maps+=(-map "0:$index")
  done

  # Vyberie titulkový indexy: prvú titulkovú stopu, zadané indexy alebo žiadne.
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

  # Overí titulkové streamy a odmietne známe obrazové titulky,
  # ktoré nemožno previesť na mov_text.
  for index in "${indices[@]}"; do
    if [[ ! "$index" =~ ^[0-9]+$ ]]; then
      echo "Neplatný index titulkov: $index"
      return 2
    fi

    stream_type=$(jq -r --arg i "$index" \
      '[.streams[]? | select((.index|tostring) == $i) | .codec_type][0] // empty' \
      <<< "$probe")

    codec_name=$(jq -r --arg i "$index" \
      '[.streams[]? | select((.index|tostring) == $i) | .codec_name][0] // empty' \
      <<< "$probe")

    if [[ "$stream_type" != "subtitle" ]]; then
      echo "Stream $index neexistuje alebo nie je titulková stopa."
      return 2
    fi

    case "$codec_name" in
      hdmv_pgs_subtitle|dvd_subtitle|dvb_subtitle|xsub)
        echo "Titulkový stream $index ($codec_name) je obrazový a nedá sa priamo previesť na mov_text."
        return 2
        ;;
    esac

    maps+=(-map "0:$index")
  done

  # Enkóduje video cez VA-API, zvuk do AAC a titulky do mov_text.
  ffmpeg -vaapi_device /dev/dri/renderD128 \
    -i "$input" \
    "${maps[@]}" \
    -vf 'format=nv12,hwupload' \
    -c:v h264_vaapi -qp "$qp" \
    -c:a aac -b:a 192k \
    -c:s mov_text \
    -movflags +faststart \
    "$output"
}


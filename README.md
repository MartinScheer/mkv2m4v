# mkvs2m4v

A fast, safe Bash utility for batch-converting `.mkv` files to `.m4v` (MP4 container), engineered for **maximum GPU acceleration (VA-API)** and **minimal CPU overhead**.

## Key Features

* **100% GPU Pipeline (VA-API):** Automatically detects available hardware render nodes (`/dev/dri/renderD*`), runs a quick sanity check, and performs both decoding and H.264 encoding directly on the GPU. Gracefully falls back to CPU (`libx264`) if VA-API is unavailable.
* **Automatic 10-bit Detection:** Uses a zero-filter hardware passthrough for standard 8-bit videos. Automatically enables GPU-based 10-bit to 8-bit color conversion (`scale_vaapi=format=nv12`) only when 10-bit sources (e.g., HEVC Main 10) are detected.
* **Smart Audio Handling:** Copies compatible audio tracks (`AAC`, `AC3`, `E-AC3`) directly without re-encoding (`-c:a copy`, near-zero CPU usage). Transcodes incompatible formats (e.g., `DTS`, `FLAC`) to 192 kbps AAC.
* **Safe Atomic Writes:** Encodes to a temporary file first and moves it to the target filename only upon 100% completion. Existing `.m4v` files are skipped unless `-f` is explicitly passed.
* **Graceful Cleanup & Resilience:** Traps `Ctrl+C` (`INT`/`TERM`) to immediately remove incomplete temporary files. A failure on a single corrupted file logs an error and continues processing the rest of the batch.

---

## Requirements

The script requires `ffmpeg`, `ffprobe`, and `jq`:

```bash
# Ubuntu / Debian
sudo apt update && sudo apt install ffmpeg jq
```

For GPU acceleration on Intel/AMD hardware, ensure the appropriate VA-API drivers are installed (e.g., `intel-media-va-driver` or `mesa-va-drivers`).

---

## Installation

1. Save the script to your machine (e.g., `~/.local/bin/mkvs2m4v.sh`).
2. Source it in your shell configuration file (`~/.bashrc` or `~/.zshrc`):

```bash
source ~/.local/bin/mkvs2m4v.sh
```

3. Reload your shell configuration:

```bash
source ~/.bashrc
```

---

## Usage

```bash
mkvs2m4v [options] [files_or_directories...]
```

### Options

| Option | Description | Default |
| :--- | :--- | :--- |
| `-a <spec>` | Audio stream selection: `auto` (first track), `-` (none), or indices (e.g., `1,2`) | `auto` |
| `-s <spec>` | Subtitle selection: `auto` (first track), `-` (none), or indices (e.g., `4,5`) | `auto` |
| `-q <0-51>` | Quality value: QP (for VA-API) or CRF (for CPU). Lower value = higher quality | `22` |
| `-m <mode>` | Encoding backend: `auto`, `vaapi` (force GPU), or `cpu` (force CPU) | `auto` |
| `-d <path>` | Explicit VA-API device path (e.g., `/dev/dri/renderD128`) | *auto-detect* |
| `-f` | Force overwrite of existing `.m4v` output files | *disabled* |
| `-h`, `--help` | Display help message | - |

### Examples

* **Convert all `.mkv` files in the current directory** (first audio, first subtitle, QP 22):
  ```bash
  mkvs2m4v
  ```
* **Convert a specific directory and overwrite existing outputs:**
  ```bash
  mkvs2m4v -f /media/drive/Movies/
  ```
* **Select specific streams and higher quality** (audio tracks 1 and 2, no subtitles, QP 20):
  ```bash
  mkvs2m4v -a 1,2 -s - -q 20 movie.mkv
  ```
* **Force CPU encoding:**
  ```bash
  mkvs2m4v -m cpu -q 19 movie.mkv
  ```
* **Legacy positional syntax (backward compatible):**
  ```bash
  mkvs2m4v auto - 20
  ```

---

## Subtitle Limitations
The M4V/MP4 container only supports text-based subtitles (`mov_text`, such as SRT or ASS). Image-based subtitles (Blu-ray PGS, DVD VobSub) cannot be directly converted to `mov_text`; the script will detect them, display a clear warning, and safely skip the file.

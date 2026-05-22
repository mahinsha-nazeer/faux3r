#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
#  download_assets.sh
#  Downloads every third-party asset used by index.html and
#  rewrites index.html to reference local copies.
# ─────────────────────────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ASSETS_DIR="$SCRIPT_DIR/assets"
FONTS_DIR="$ASSETS_DIR/fonts"
CSS_DIR="$ASSETS_DIR/css"
INDEX="$SCRIPT_DIR/index.html"

# ── colour helpers ────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; CYAN='\033[0;36m'
YELLOW='\033[1;33m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
die()     { echo -e "${RED}[ERROR]${RESET} $*" >&2; exit 1; }

# ── dependency check ─────────────────────────────────────────────
for cmd in curl sed grep; do
  command -v "$cmd" &>/dev/null || die "'$cmd' is required but not found. Install it and retry."
done

# ── create directory structure ───────────────────────────────────
mkdir -p "$FONTS_DIR" "$CSS_DIR"
info "Asset directories ready:"
info "  fonts → $FONTS_DIR"
info "  css   → $CSS_DIR"

# ─────────────────────────────────────────────────────────────────
#  STEP 1 — Download the Google Fonts CSS
#  We request woff2 format via a modern Chrome UA so we get
#  the most compressed format available.
# ─────────────────────────────────────────────────────────────────
GFONTS_URL="https://fonts.googleapis.com/css2?family=Share+Tech+Mono&family=Orbitron:wght@400;700;900&display=swap"
GFONTS_CSS="$CSS_DIR/fonts.css"
GFONTS_UA="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

info "Downloading Google Fonts CSS …"
curl -fsSL \
     -A "$GFONTS_UA" \
     -H "Accept: text/css,*/*;q=0.1" \
     "$GFONTS_URL" \
     -o "$GFONTS_CSS" \
  || die "Failed to download Google Fonts CSS."
success "Saved → assets/css/fonts.css"

# ─────────────────────────────────────────────────────────────────
#  STEP 2 — Extract every font URL and download each .woff2 file
# ─────────────────────────────────────────────────────────────────
info "Parsing font file URLs from CSS …"

mapfile -t FONT_URLS < <(grep -oP 'https://[^)]+\.woff2' "$GFONTS_CSS")

if [[ ${#FONT_URLS[@]} -eq 0 ]]; then
  # fallback: try woff if woff2 not found (older curl / UA)
  mapfile -t FONT_URLS < <(grep -oP 'https://[^)]+\.woff' "$GFONTS_CSS")
fi

[[ ${#FONT_URLS[@]} -eq 0 ]] && die "No font URLs found in the downloaded CSS. Check $GFONTS_CSS manually."

info "Found ${#FONT_URLS[@]} font file(s) to download."

declare -A URL_TO_LOCAL   # maps full URL → relative path used in rewritten CSS

for url in "${FONT_URLS[@]}"; do
  # derive a stable filename from the URL: take the last path segment
  # and append a short hash so collisions across font families are avoided
  basename_part="$(basename "$url" | sed 's/[?&].*$//')"
  url_hash="$(printf '%s' "$url" | cksum | cut -d' ' -f1)"
  local_name="${url_hash}_${basename_part}"
  local_path="$FONTS_DIR/$local_name"
  relative_path="assets/fonts/$local_name"   # relative to index.html

  if [[ -f "$local_path" ]]; then
    warn "Already exists, skipping: $local_name"
  else
    info "Downloading: $basename_part …"
    curl -fsSL "$url" -o "$local_path" \
      || { warn "Failed to download $url — skipping."; continue; }
    success "Saved → $relative_path"
  fi

  URL_TO_LOCAL["$url"]="$relative_path"
done

# ─────────────────────────────────────────────────────────────────
#  STEP 3 — Rewrite fonts.css: replace remote font URLs with local
# ─────────────────────────────────────────────────────────────────
info "Rewriting assets/css/fonts.css to use local font paths …"

# Build a sed script that replaces each remote URL with ../fonts/<file>
SED_SCRIPT=""
for url in "${!URL_TO_LOCAL[@]}"; do
  local_rel="../fonts/$(basename "${URL_TO_LOCAL[$url]}")"
  # escape special chars for sed
  escaped_url="$(printf '%s' "$url" | sed 's/[\/&]/\\&/g')"
  escaped_local="$(printf '%s' "$local_rel" | sed 's/[\/&]/\\&/g')"
  SED_SCRIPT+="s|${escaped_url}|${escaped_local}|g;"
done

sed -i "$SED_SCRIPT" "$GFONTS_CSS"
success "fonts.css patched with local paths."

# ─────────────────────────────────────────────────────────────────
#  STEP 4 — Rewrite index.html
#  Replace the two Google Fonts <link> tags with a single local one
# ─────────────────────────────────────────────────────────────────
info "Rewriting index.html to use local assets …"

# Create a backup
cp "$INDEX" "$INDEX.bak"
info "Backup saved → index.html.bak"

# Remove the preconnect link and the Google Fonts stylesheet link,
# then insert a local <link> for our downloaded fonts.css
python3 - "$INDEX" <<'PYEOF'
import sys, re

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    html = f.read()

# Remove preconnect to fonts.googleapis.com / fonts.gstatic.com
html = re.sub(
    r'\s*<link rel="preconnect" href="https://fonts\.(googleapis|gstatic)\.com"[^>]*>\n?',
    '',
    html
)

# Replace Google Fonts stylesheet link with local reference
html = re.sub(
    r'<link href="https://fonts\.googleapis\.com/css2[^"]*" rel="stylesheet">',
    '<link href="assets/css/fonts.css" rel="stylesheet">',
    html
)

with open(path, 'w', encoding='utf-8') as f:
    f.write(html)

print("index.html updated successfully.")
PYEOF

success "index.html now references only local assets."

# ─────────────────────────────────────────────────────────────────
#  STEP 5 — Summary
# ─────────────────────────────────────────────────────────────────
echo ""
echo -e "${BOLD}${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo -e "${BOLD}  DONE — All third-party assets are now local.${RESET}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo ""
echo -e "  ${CYAN}Directory layout:${RESET}"
find "$ASSETS_DIR" -type f | sort | while read -r f; do
  rel="${f#$SCRIPT_DIR/}"
  size="$(du -sh "$f" 2>/dev/null | cut -f1)"
  printf "    %-48s %s\n" "$rel" "$size"
done
echo ""
echo -e "  ${CYAN}index.html${RESET} now loads fonts from ${BOLD}assets/css/fonts.css${RESET}"
echo -e "  Original backed up as ${BOLD}index.html.bak${RESET}"
echo ""

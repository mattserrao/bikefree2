#!/usr/bin/env bash
# Install the pinned third-party Godot plugins into addons/.
#
#   tools/install_addons.sh            install (or reinstall) every plugin
#   tools/install_addons.sh gdble      just one: gdble | terrain_3d | road_generator | sky_3d
#
# Pins live here and in PLAN.md ("Pinned versions"). Change both together, and only together with
# a test on the M4 Air. Git checkouts are pinned by commit; the Terrain3D zip by sha256.
# Needs: git, curl, unzip, shasum (all present on macOS).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ADDONS="$ROOT/addons"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# --- pins -----------------------------------------------------------------------------------------
# GDBLE 0.6.0, main after the rebuilt macOS libraries (BUILD_INFO.json release_ready = true).
GDBLE_REPO="https://github.com/Fantety/GDBLE"
GDBLE_COMMIT="ecae959ef60b631b3538fad4745ddc482ade8740"
# Terrain3D 1.1.0-stable (Godot 4.5–4.8).
TERRAIN3D_URL="https://github.com/TokisanGames/Terrain3D/releases/download/v1.1.0-stable/Terrain3D_v1.1.0-stable.zip"
TERRAIN3D_SHA256="51b78bc758f5759cbc8eaaab14e5cf4e8661717e265fdd760f5abf945f15b243"
# Godot Road Generator 0.9.5.
ROADGEN_REPO="https://github.com/TheDuckCow/godot-road-generator"
ROADGEN_COMMIT="7cbefde04e57a84499c5d8ba636c9cb4fd7d22c0"
# Sky3D 2.1.0.
SKY3D_REPO="https://github.com/TokisanGames/Sky3D"
SKY3D_COMMIT="6e151bc3d941906643443b3751a1df545a08feda"
# ---------------------------------------------------------------------------------------------------

say() { printf '\033[1m%s\033[0m\n' "$*"; }

sha256() {
  if command -v shasum >/dev/null; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi
}

# Fetch one commit of a repo (shallow) and copy one folder of it into addons/.
from_git() {   # repo commit src_dir dest_name
  local repo="$1" commit="$2" src="$3" dest="$4" dir="$TMP/$4"
  git init -q "$dir"
  git -C "$dir" remote add origin "$repo"
  git -C "$dir" fetch -q --depth 1 origin "$commit"
  git -C "$dir" checkout -q FETCH_HEAD
  rm -rf "${ADDONS:?}/$dest"
  cp -R "$dir/$src" "$ADDONS/$dest"
  echo "$repo @ $commit" > "$ADDONS/$dest/.pinned"
}

install_gdble() {
  say "GDBLE 0.6.0 (@${GDBLE_COMMIT:0:7})"
  from_git "$GDBLE_REPO" "$GDBLE_COMMIT" addons/gdble gdble
}

install_terrain_3d() {
  say "Terrain3D 1.1.0"
  curl -fsSL -o "$TMP/terrain3d.zip" "$TERRAIN3D_URL"
  local got; got="$(sha256 "$TMP/terrain3d.zip")"
  if [ "$got" != "$TERRAIN3D_SHA256" ]; then
    echo "Terrain3D zip checksum mismatch: got $got" >&2; exit 1
  fi
  unzip -q "$TMP/terrain3d.zip" -d "$TMP/terrain3d"
  rm -rf "${ADDONS:?}/terrain_3d"
  cp -R "$TMP/terrain3d/addons/terrain_3d" "$ADDONS/terrain_3d"
  echo "$TERRAIN3D_URL sha256 $TERRAIN3D_SHA256" > "$ADDONS/terrain_3d/.pinned"
}

install_road_generator() {
  say "Godot Road Generator 0.9.5"
  from_git "$ROADGEN_REPO" "$ROADGEN_COMMIT" addons/road-generator road-generator
}

install_sky_3d() {
  say "Sky3D 2.1.0"
  from_git "$SKY3D_REPO" "$SKY3D_COMMIT" addons/sky_3d sky_3d
}

mkdir -p "$ADDONS"
targets=("${@:-gdble terrain_3d road_generator sky_3d}")
for t in ${targets[@]}; do
  case "$t" in
    gdble) install_gdble ;;
    terrain_3d) install_terrain_3d ;;
    road_generator) install_road_generator ;;
    sky_3d) install_sky_3d ;;
    *) echo "Unknown plugin: $t (gdble | terrain_3d | road_generator | sky_3d)" >&2; exit 2 ;;
  esac
done

# macOS: files downloaded with curl aren't quarantined, but clear the flag in case a zip was
# fetched through a browser, or Gatekeeper refuses to load the plugins' .dylib/.framework files.
if [ "$(uname)" = "Darwin" ]; then
  xattr -dr com.apple.quarantine "$ADDONS" 2>/dev/null || true
fi

say "Done. Open the project in Godot 4.7.2; enable editor plugins under Project > Project Settings > Plugins when you need them."

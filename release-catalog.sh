#!/bin/bash
# End-to-end release helper for MikroWizard Connection Template Catalogs.
# Builds dist/catalog.json from catalog/, signs it with an offline Ed25519 key,
# verifies the signature against public.b64, and optionally bundles/publishes it.
#
# Usage:
#   ./release-catalog.sh --key /path/to/private.pem [options]
#
# Options:
#   --key FILE         Required. Path to the offline Ed25519 private key (private.pem).
#   --previous FILE    Previous signed catalog.json for revision/hash diffing.
#                      If omitted, uses dist/catalog.json when validly signed.
#   --version N        Explicit catalog_version override (default: previous + 1).
#   --bundle DIR       Copy dist/catalog.json and .sig into DIR (e.g. mikroman/py/template_catalog).
#   --channel CH       Publish channel for mikrowizard.com: stable (default) or beta.
#   --gh-release       Create GitHub release catalog-<N> with dist/catalog.json(.sig).
#   --publish          Upload signed catalog to mikrowizard.com via ./publish.sh
#                      (requires WP_USER and WP_APP_PASSWORD env vars).
#   -h, --help         Show this help text.

set -euo pipefail

cd "$(dirname "$0")"

KEY=""
PREVIOUS=""
VERSION=""
BUNDLE_DIR=""
CHANNEL="stable"
DO_GH=0
DO_PUBLISH=0

while [ $# -gt 0 ]; do
    case "$1" in
        --key)        KEY="${2:?--key requires a path}"; shift 2 ;;
        --previous)   PREVIOUS="${2:?--previous requires a path}"; shift 2 ;;
        --version)    VERSION="${2:?--version requires a number}"; shift 2 ;;
        --bundle)     BUNDLE_DIR="${2:?--bundle requires a directory}"; shift 2 ;;
        --channel)    CHANNEL="${2:?--channel requires stable or beta}"; shift 2 ;;
        --gh-release) DO_GH=1; shift ;;
        --publish)    DO_PUBLISH=1; shift ;;
        -h|--help)
            sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

[ -n "$KEY" ] || { echo "ERROR: --key /path/to/private.pem is required." >&2; exit 2; }
[ -f "$KEY" ] || { echo "ERROR: private key not found: $KEY" >&2; exit 1; }
[ "$CHANNEL" = "stable" ] || [ "$CHANNEL" = "beta" ] || { echo "ERROR: --channel must be stable or beta" >&2; exit 2; }

if [ "$DO_PUBLISH" -eq 1 ]; then
    : "${WP_USER:?--publish requires WP_USER to be set}"
    : "${WP_APP_PASSWORD:?--publish requires WP_APP_PASSWORD to be set}"
fi

if [ -z "$PREVIOUS" ] && [ -f dist/catalog.json ] && [ -f dist/catalog.json.sig ]; then
    if python3 tools/catalog_tool.py verify --pub public.b64 dist/catalog.json >/dev/null 2>&1; then
        PREVIOUS="dist/catalog.json"
    else
        echo "WARNING: dist/catalog.json is not validly signed against dist/catalog.json.sig; pass --previous explicitly or verify." >&2
        exit 1
    fi
fi

BUILD_ARGS=(--src catalog --out dist/catalog.json.new)
[ -n "$PREVIOUS" ] && BUILD_ARGS+=(--previous "$PREVIOUS")
[ -n "$VERSION" ] && BUILD_ARGS+=(--version "$VERSION")

echo "==> Building catalog..."
python3 tools/catalog_tool.py build "${BUILD_ARGS[@]}"
mv dist/catalog.json.new dist/catalog.json

echo "==> Signing dist/catalog.json..."
python3 tools/catalog_tool.py sign --key "$KEY" dist/catalog.json

echo "==> Verifying signature & schema..."
python3 tools/catalog_tool.py verify --pub public.b64 dist/catalog.json

CAT_VER=$(python3 -c 'import json; print(json.load(open("dist/catalog.json", encoding="utf-8"))["catalog_version"])')
echo "==> Built and signed catalog_version=$CAT_VER"

if [ -n "$BUNDLE_DIR" ]; then
    mkdir -p "$BUNDLE_DIR"
    cp dist/catalog.json dist/catalog.json.sig "$BUNDLE_DIR/"
    echo "==> Bundled catalog.json and catalog.json.sig into $BUNDLE_DIR"
fi

if [ "$DO_GH" -eq 1 ]; then
    echo "==> Creating GitHub release catalog-$CAT_VER..."
    gh release create "catalog-$CAT_VER" dist/catalog.json dist/catalog.json.sig \
        --title "Template Catalog v$CAT_VER" \
        --notes "Signed MikroWizard device template catalog version $CAT_VER."
fi

if [ "$DO_PUBLISH" -eq 1 ]; then
    echo "==> Publishing catalog-$CAT_VER ($CHANNEL) to mikrowizard.com..."
    ./publish.sh dist/catalog.json "$CHANNEL"
fi

echo
echo "Done. Next reminders:"
echo "  1. Commit & push this repo ONLY after signing (CI checks dist/catalog.json.sig):"
echo "       git add .gitignore catalog dist/catalog.json dist/catalog.json.sig publish.sh release-catalog.sh && git commit -m 'Release template catalog v$CAT_VER' && git push origin master"
if [ "$DO_GH" -eq 0 ]; then
    echo "  2. Create the GitHub fallback release (must stay Latest):"
    echo "       gh release create catalog-$CAT_VER dist/catalog.json dist/catalog.json.sig"
fi
if [ "$DO_PUBLISH" -eq 0 ]; then
    echo "  3. Publish to mikrowizard.com:"
    echo "       WP_USER=... WP_APP_PASSWORD='...' ./publish.sh dist/catalog.json $CHANNEL"
fi

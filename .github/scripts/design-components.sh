#!/usr/bin/env bash
# Puts the three licensed design components into website/components/design/ before a website build.
#
# The files come from a third-party design library whose terms allow using them in the site but not republishing
# their source, so they are git-ignored and never in the public repo (docs/DEPLOY.md).
#
#   DESIGN_COMPONENTS set   → unpack it (an xz tarball of components/design, base64) and print "real".
#   DESIGN_COMPONENTS empty → write small placeholders with the same default exports so the site still type-checks and
#                             builds (forks, or before the secret exists), and print "placeholder".
# If the files are already there (a local checkout), they are left alone.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dir="$root/website/components/design"
names=(ActivityHeatmap FileHatch WetPaint)

have_all() { for n in "${names[@]}"; do [ -s "$dir/$n.tsx" ] || return 1; done; }

if have_all; then
  echo real
  exit 0
fi

if [ -n "${DESIGN_COMPONENTS:-}" ]; then
  mkdir -p "$root/website"
  printf '%s' "$DESIGN_COMPONENTS" | base64 -d | xz -d | tar -xf - -C "$root/website"
  have_all || { echo "::error::DESIGN_COMPONENTS did not contain all of: ${names[*]}" >&2; exit 1; }
  echo real
  exit 0
fi

mkdir -p "$dir"
for n in "${names[@]}"; do
  cat > "$dir/$n.tsx" <<TSX
// Placeholder written by .github/scripts/design-components.sh: the real component is licensed and not in the repo.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export default function $n(props: any) {
  return props.children ?? null;
}
TSX
done
echo "::notice title=Design components missing::Built with placeholders for ${names[*]}. Set the DESIGN_COMPONENTS secret to build the real site (docs/DEPLOY.md)." >&2
echo placeholder

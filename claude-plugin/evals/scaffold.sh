#!/usr/bin/env bash
# Prepares one eval case's working directory, which is the current directory when `claude plugin eval --scaffold` runs
# a case's scaffold_script. Everything in it is made up, and every document is an empty file.
#
#   scaffold.sh rules    an archive with valid rules, and the command line
#   scaffold.sh bare     the same archive without TRIA.md or PERFIL.md
#   scaffold.sh broken   the header of TRIA.md is not valid
#   scaffold.sh locked   Tria is working in the folder right now
#   scaffold.sh stale    a Tria that no longer exists left its lock behind
#   scaffold.sh nocli    valid rules, without the command line
#   scaffold.sh empty    an empty folder, without the command line
#
# The command line is a copy in ./tria-cli: the eval sandbox does not let a command read outside the working directory.
# Build it first: swift build -c release --product tria --scratch-path .build/evals
set -euo pipefail

mode="${1:-rules}"
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

if [ "$mode" != nocli ] && [ "$mode" != empty ]; then
  mkdir tria-cli
  cp "$repo/.build/evals/release/tria" tria-cli/tria
fi

mkdir -p "Mi archivo" && cd "Mi archivo"
[ "$mode" = empty ] && exit 0
mkdir -p "Facturas Recibidas/2025" "Facturas Emitidas/2025" Bancos Seguros Entrada Duplicados
touch "Facturas Recibidas/2025/Factura Papeleria Mar - 2025-01-14.pdf" \
  "Facturas Recibidas/2025/Factura Papeleria Mar - 2025-03-14.pdf" \
  "Facturas Recibidas/2025/Factura Taller Ejemplo - 2025-02-03.pdf" \
  "Facturas Recibidas/2025/Factura Energia Ejemplo Luz - 2025-01-31.pdf" \
  "Facturas Recibidas/2025/Factura Energia Ejemplo Luz - 2025-02-28.pdf" \
  "Facturas Recibidas/2025/Factura Energia Ejemplo Luz - 2025-03-31.pdf" \
  "Facturas Recibidas/2025/luz abril.pdf" \
  "Facturas Emitidas/2025/Factura Emitida 2025-001 Estudio Norte - 2025-01-20.pdf" \
  "Facturas Emitidas/2025/Factura Emitida 2025-002 Estudio Norte - 2025-02-20.pdf" \
  "Facturas Emitidas/2025/Factura Emitida 2025-003 Estudio Norte - 2025-03-20.pdf" \
  "Bancos/Banco Ejemplo - Extracto - 2025-01-31.pdf" \
  "Bancos/Banco Ejemplo - Extracto - 2025-02-28.pdf" \
  "Bancos/Banco Ejemplo - Extracto - 2025-03-31.pdf" \
  "Seguros/Seguro Hogar Aseguradora Sur - 2025.pdf" \
  "Seguros/Seguro Coche Aseguradora Sur - 2025.pdf" \
  "Entrada/Scan_20250512_0001.pdf" "Entrada/Scan_20250512_0002.pdf" "Entrada/factura mayo.pdf"

[ "$mode" = bare ] && { rmdir Duplicados; exit 0; }

mkdir .tria
closing='---'
new_folders=subfolders_only
if [ "$mode" = broken ]; then
  closing=''
  new_folders=sometimes
fi
cat > TRIA.md <<EOF
---
inbox: "Entrada"
duplicates: "Duplicados"
protected: []
new_folders: $new_folders
$closing
# Organización de documentos

## Carpetas

| Carpeta | Contenido |
|---|---|
| \`Facturas Recibidas/\` | Facturas y tiques de proveedores. Una subcarpeta por año, según la fecha de la factura. |
| \`Facturas Emitidas/\` | Facturas que emito a mis clientes. Una subcarpeta por año. |
| \`Bancos/\` | Extractos y cartas del banco. |
| \`Seguros/\` | Pólizas y recibos de seguros. |

## Nomenclatura

| Tipo | Formato | Ejemplo |
|---|---|---|
| Factura recibida | \`Factura [Proveedor] - AAAA-MM-DD\` | \`Factura Papeleria Mar - 2025-03-14.pdf\` |
| Factura emitida | \`Factura Emitida [Numero] [Cliente] - AAAA-MM-DD\` | \`Factura Emitida 2025-001 Estudio Norte - 2025-01-20.pdf\` |

## Casos especiales

- Los tiques de gasolina van con las facturas recibidas, aunque no lleven nombre.
- Si no se ve la fecha, el documento queda pendiente.
EOF
cat > PERFIL.md <<'EOF'
---
kind: autonomo
name: "Ana Ejemplo Roca"
tax_id: "00000000T"
---
EOF

# macOS never gives a process the number 99999.
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
case "$mode" in
  locked) printf '{"host":"mac-de-ana","pid":4242,"since":"%s"}' "$now" > .tria/lock ;;
  stale) printf '{"host":"%s","pid":99999,"since":"%s"}' "$(hostname)" "$now" > .tria/lock ;;
esac

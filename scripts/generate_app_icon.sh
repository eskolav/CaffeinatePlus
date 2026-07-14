#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESOURCES_DIR="${ROOT}/Resources"
ICON_PNG="${RESOURCES_DIR}/AppIcon.png"
ICONSET_DIR="${RESOURCES_DIR}/AppIcon.iconset"
ICON_ICNS="${RESOURCES_DIR}/AppIcon.icns"

mkdir -p "${RESOURCES_DIR}"

ICON_PNG="${ICON_PNG}" swift - <<'SWIFT'
import AppKit

let size: CGFloat = 1024
let background = NSColor(calibratedRed: 32/255, green: 33/255, blue: 36/255, alpha: 1)
let symbolColor = NSColor(calibratedRed: 230/255, green: 230/255, blue: 230/255, alpha: 1)
let radius = size * 0.2

let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let rect = NSRect(x: 0, y: 0, width: size, height: size)
let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
background.setFill()
path.fill()

if let symbol = NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: nil) {
    let config = NSImage.SymbolConfiguration(pointSize: size * 0.55, weight: .regular)
    let configured = symbol.withSymbolConfiguration(config) ?? symbol
    configured.isTemplate = true
    let symbolSize = configured.size
    let symbolRect = NSRect(
        x: (size - symbolSize.width) / 2,
        y: (size - symbolSize.height) / 2,
        width: symbolSize.width,
        height: symbolSize.height
    )
    symbolColor.set()
    configured.draw(in: symbolRect, from: .zero, operation: .sourceAtop, fraction: 1)
}

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let pngData = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to render icon PNG.")
}

let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ICON_PNG"] ?? "")
try pngData.write(to: url)
SWIFT

rm -rf "${ICONSET_DIR}"
mkdir -p "${ICONSET_DIR}"

for size in 16 32 128 256 512 1024; do
  sips -z "${size}" "${size}" "${ICON_PNG}" --out "${ICONSET_DIR}/icon_${size}x${size}.png" >/dev/null
done
for size in 16 32 128 256 512; do
  double=$((size * 2))
  sips -z "${double}" "${double}" "${ICON_PNG}" --out "${ICONSET_DIR}/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "${ICONSET_DIR}" -o "${ICON_ICNS}"
rm -rf "${ICONSET_DIR}"

echo "Generated ${ICON_ICNS}"

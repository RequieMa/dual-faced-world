#!/usr/bin/env python3
"""Downscale embedded GLB textures in place (or to a new file) without touching
meshes, skins, materials or accessors.

Why: the runtime loads avatars with GLTFDocument.append_from_file(), which decodes
every embedded PNG synchronously during scene startup. soyo.glb carries three
4096x4096 PNGs; decoding them costs ~0.5 s on the target machine even though the
character is only shown through 480x270 monitor feeds.

Usage:
    python3 tools/optimize_avatar_glb.py src.glb --out dst.glb --max-size 1024

Only bufferViews referenced by glTF images are replaced. Other bufferViews are
copied verbatim; accessor indices, materials and skins stay unchanged.
"""

from __future__ import annotations

import argparse
import io
import json
import struct
import sys
from pathlib import Path

from PIL import Image

JSON_CHUNK = 0x4E4F534A
BIN_CHUNK = 0x004E4942


def read_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    magic, version, total = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2:
        raise ValueError(f"{path}: not a glTF 2.0 binary")
    offset = 12
    doc = None
    bin_chunk = b""
    while offset < total:
        length, chunk_type = struct.unpack_from("<II", data, offset)
        offset += 8
        payload = data[offset:offset + length]
        offset += length
        if chunk_type == JSON_CHUNK:
            doc = json.loads(payload.decode("utf-8").rstrip("\x00 "))
        elif chunk_type == BIN_CHUNK:
            bin_chunk = payload
    if doc is None:
        raise ValueError(f"{path}: missing JSON chunk")
    return doc, bin_chunk


def downscale_image(raw: bytes, max_size: int) -> tuple[bytes, tuple[int, int], tuple[int, int]]:
    image = Image.open(io.BytesIO(raw))
    width, height = image.size
    if max(width, height) <= max_size:
        return raw, (width, height), (width, height)
    scale = max_size / float(max(width, height))
    target = (max(1, round(width * scale)), max(1, round(height * scale)))
    resized = image.convert("RGBA" if "A" in image.getbands() else "RGB")
    resized = resized.resize(target, Image.Resampling.LANCZOS)
    buffer = io.BytesIO()
    resized.save(buffer, format="PNG", optimize=True)
    return buffer.getvalue(), (width, height), target


def optimize(src: Path, dst: Path, max_size: int) -> None:
    doc, bin_chunk = read_glb(src)
    images = doc.get("images", [])
    views = doc.get("bufferViews", [])
    if not images or not views:
        print(f"{src.name}: no embedded images, copied unchanged")
        dst.write_bytes(src.read_bytes())
        return

    # glTF image bufferViews must not be accessor targets; verify before replacing.
    accessor_views = {a["bufferView"] for a in doc.get("accessors", []) if "bufferView" in a}
    image_views: dict[int, int] = {}
    for image_index, image in enumerate(images):
        view_index = image.get("bufferView")
        if view_index is None or image.get("uri"):
            continue
        if view_index in accessor_views:
            raise ValueError(f"image {image_index} shares an accessor bufferView {view_index}")
        image_views[view_index] = image_index

    replacements: dict[int, bytes] = {}
    for view_index, image_index in image_views.items():
        view = views[view_index]
        start = int(view.get("byteOffset", 0))
        length = int(view["byteLength"])
        raw = bin_chunk[start:start + length]
        try:
            new_raw, old_size, new_size = downscale_image(raw, max_size)
        except Exception as exc:  # noqa: BLE001 - report the offending image
            raise ValueError(f"image {image_index}: {exc}") from exc
        if new_raw is not raw:
            replacements[view_index] = new_raw
            print(f"  image {image_index}: {old_size[0]}x{old_size[1]} -> "
                  f"{new_size[0]}x{new_size[1]} ({len(raw) // 1024} KB -> "
                  f"{len(new_raw) // 1024} KB)")

    if not replacements:
        print(f"{src.name}: all images already <= {max_size}px, copied unchanged")
        dst.write_bytes(src.read_bytes())
        return

    rebuilt = bytearray()
    for view_index, view in enumerate(views):
        start = int(view.get("byteOffset", 0))
        length = int(view["byteLength"])
        raw = replacements.get(view_index, bin_chunk[start:start + length])
        rebuilt.extend(b"\x00" * ((-len(rebuilt)) % 4))
        view["byteOffset"] = len(rebuilt)
        view["byteLength"] = len(raw)
        rebuilt.extend(raw)
    rebuilt.extend(b"\x00" * ((-len(rebuilt)) % 4))
    if doc.get("buffers"):
        doc["buffers"][0]["byteLength"] = len(rebuilt)

    json_bytes = json.dumps(doc, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    json_bytes += b" " * ((-len(json_bytes)) % 4)
    total = 12 + 8 + len(json_bytes) + 8 + len(rebuilt)
    with dst.open("wb") as handle:
        handle.write(struct.pack("<4sII", b"glTF", 2, total))
        handle.write(struct.pack("<II", len(json_bytes), JSON_CHUNK))
        handle.write(json_bytes)
        handle.write(struct.pack("<II", len(rebuilt), BIN_CHUNK))
        handle.write(rebuilt)
    print(f"{src.name} -> {dst.name}: {src.stat().st_size // 1024} KB -> "
          f"{dst.stat().st_size // 1024} KB")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("--out", type=Path, default=None)
    parser.add_argument("--max-size", type=int, default=1024,
                        help="maximum width/height of embedded textures (px)")
    args = parser.parse_args()
    output = args.out or args.input.with_name(args.input.stem + "_optimized.glb")
    try:
        optimize(args.input, output, args.max_size)
    except Exception as exc:  # noqa: BLE001 - CLI boundary
        print(f"FAILED: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

"""Render single-colour part thumbnails locally (macOS, clang++, Python 3.10+, NumPy).

python3 Scripts/generate-part-art.py /path/to/complete.zip BrickHub/PartArt.bin
Input: https://library.ldraw.org/library/updates/complete.zip (LDraw.org 2026-11)
SHA256: 5aa29ab0e89f8956922eb3ccee8bdc98b99c1b51f2766ca3419315b9ad210241
The official library's CAreadme.txt covers 2D rendering. Distribute no meshes.
"""
import argparse
import re
import struct
import subprocess
import tempfile
import zipfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
from pathlib import Path

import numpy as np


class Unsupported(Exception):
    """Decorated, multi-colour or excessively complex geometry."""


class Library:
    def __init__(self, archive):
        self.archive = archive
        self.names = {n.lower(): n for n in archive.namelist()}

    def models(self):
        for path in sorted(self.names):
            match = re.fullmatch(r'ldraw/parts/(\d+[a-z]?)\.dat', path)
            if not match:
                continue
            part = match[1]
            title = self.archive.read(self.names[path]).splitlines()[0][2:].decode().strip()
            # Retain ordinary mold revisions (3023 -> 3023b), not unrelated old IDs.
            if title.startswith('~Moved to '):
                dest = title.split()[2]
                if not re.fullmatch(part + '[a-z]', dest):
                    continue
                title = self.archive.read(self.names[f'ldraw/parts/{dest}.dat']).splitlines()[0][2:].decode().strip()
            if title.startswith(('~', '_', '=', 'Sticker', 'Minifig', 'Figure', 'Duplo', 'Electric', 'Sheet', 'Cardboard')):
                continue
            if not re.search('Pattern|Sticker|Shortcut', title, re.I):
                yield part, title

    @lru_cache(maxsize=256)
    def mesh(self, name):
        path = self.names.get('ldraw/parts/' + name) or self.names['ldraw/p/' + name]
        chunks, triangles = [], []
        for line in self.archive.read(path).splitlines():
            p = line.split()
            if not p or p[0] not in (b'1', b'3', b'4'):
                continue
            if p[1] != b'16':  # LDraw's inherited colour
                raise Unsupported
            if p[0] == b'1':
                child = self.mesh(b' '.join(p[14:]).decode().lower().replace('\\', '/'))
                offset = np.asarray(p[2:5], float)
                matrix = np.asarray(p[5:14], float).reshape(3, 3)
                chunks.append(child @ matrix.T + offset)
            else:
                triangles.append(p[2:11])
                if p[0] == b'4':
                    triangles.append(p[2:5] + p[8:14])
        if sum(map(len, chunks)) + len(triangles) > 100000:
            raise Unsupported
        chunks.append(np.asarray(triangles, float).reshape(-1, 3, 3))
        return np.concatenate(chunks)


def project(part, title, mesh):
    angle = (-32, 30)
    if part == '4070':
        angle = (145, 22)
    elif title.startswith('Technic Gear'):
        angle = (-23, 22)
    elif title.startswith('Technic'):
        angle = (-25, 22)
    elif title.startswith('Slope'):
        angle = (-36, 25)
    az, el = np.deg2rad(angle)
    c, s = np.cos(az), np.sin(az)
    u, v = np.cos(el), np.sin(el)
    mesh = mesh @ np.array([[c, 0, -s], [s*v, u, c*v], [s*u, -v, c*u]]).T
    low, high = mesh.min((0, 1)), mesh.max((0, 1))
    mesh -= (low + high) / 2
    mesh *= 608 / max((high - low)[:2])
    mesh += [319.5, 319.5, 0]
    return np.ascontiguousarray(mesh)


def png(render, mesh):
    pixels = subprocess.run([render], input=mesh.tobytes(), stdout=subprocess.PIPE, check=True).stdout
    # PNG scanlines use filter 0; no metadata, colour conversion or timestamps.
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data))
    header = struct.pack('>IIBBBBB', 160, 160, 8, 6, 0, 0, 0)
    rows = b''.join(b'\0' + pixels[i:i+640] for i in range(0, len(pixels), 640))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(rows, 9))
            + chunk(b'IEND', b''))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--parts', nargs='+', help='Only render these IDs for a preview')
    args = parser.parse_args()
    cache = Path.home() / 'Library/Caches/agent-scratch/BrickHub'
    cache.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=cache) as tmp, zipfile.ZipFile(args.archive) as archive:
        render = Path(tmp) / 'render'
        subprocess.run(['clang++', '-std=c++17', '-O3', Path(__file__).with_name('PartArt.cpp'),
                        '-o', render], check=True)
        library = Library(archive)
        images = {}
        with ThreadPoolExecutor(max_workers=6) as pool:
            for part, title in library.models():
                if args.parts and part not in args.parts:
                    continue
                try:
                    mesh = library.mesh(part + '.dat')
                except Unsupported:
                    continue
                if len(mesh):
                    images[part] = pool.submit(png, render, project(part, title, mesh))
        entries = {part: future.result() for part, future in images.items()}
        if not entries:
            parser.error('No matching parts')
        index = ''.join(f'{part} {len(data)}\n' for part, data in entries.items()).encode()
        args.output.write_bytes(index + b'\n' + b''.join(entries.values()))
        print(f'{len(entries)} parts, {args.output.stat().st_size:,} bytes')


if __name__ == '__main__':
    main()

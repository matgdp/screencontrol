"""Generate precise display-outline icons with Python's standard library."""
from pathlib import Path
import struct
import zlib

output = Path(__file__).resolve().parents[1] / "StreamDeck/com.matwebapps.screencontrol.sdPlugin/images"
output.mkdir(parents=True, exist_ok=True)

def icon(size, filename, monochrome=False):
    rows = []
    for y in range(size):
        row = bytearray()
        for x in range(size):
            px, py = x / size, y / size
            color = (0, 0, 0, 0)
            for left, top, right, bottom, tint in [(.12, .16, .88, .57, (244, 167, 44)), (.32, .59, .68, .84, (58, 159, 244))]:
                if left <= px <= right and top <= py <= bottom:
                    border = min(px-left, right-px, py-top, bottom-py) < .025
                    rgb = (225, 225, 225) if monochrome else tint
                    color = (*rgb, 255 if border else 65)
            row.extend(color)
        rows.append(b'\x00' + row)
    def chunk(kind, data):
        return struct.pack('!I', len(data)) + kind + data + struct.pack('!I', zlib.crc32(kind + data) & 0xffffffff)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('!2I5B', size, size, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(b''.join(rows))) + chunk(b'IEND', b'')
    (output / filename).write_bytes(png)

for name, size, mono in [('plugin', 256, False), ('category', 28, True), ('action', 20, True), ('key', 72, False)]:
    icon(size, f'{name}.png', mono)
    icon(size * 2, f'{name}@2x.png', mono)

"""Repack the attributed DualSense Studio GLB. No external Python packages required."""
import hashlib
import json
import math
import struct
import sys
from pathlib import Path

source = Path(sys.argv[1]).read_bytes()
if hashlib.sha256(source).hexdigest() != 'e55e172f3a6704769818954970fda2d29038a31f85ba7358a36d0549df4f9d30':
    raise ValueError("Expected the DualSense Studio mesh listed in Controller3D/Credits.txt")
length, = struct.unpack_from('<I', source, 12)
model = json.loads(source[20:20+length])
vertices, indices = [], []


def values(index):
    item = model['accessors'][index]
    view = model['bufferViews'][item['bufferView']]
    unpacker = struct.Struct({5126: '<3f', 5123: '<H', 5125: '<I'}[item['componentType']])
    offset = 28 + length + view.get('byteOffset', 0) + item.get('byteOffset', 0)
    stride = view.get('byteStride', unpacker.size)
    for i in range(item['count']):
        yield unpacker.unpack_from(source, offset + stride*i)


def vertex(part, pos, normal):
    vertices.append(struct.pack('<8h', *(round(p * 10000) for p in pos), part,
                                *(round(n * 32767) for n in normal), 0))


for number, node in enumerate(model['nodes'][1:], 1):
    primitive = model['meshes'][node['mesh']]['primitives'][0]
    attributes = primitive['attributes']
    base = len(vertices)
    indices.extend(base + i for i, in values(primitive['indices']))
    for pos, normal in zip(values(attributes['POSITION']), values(attributes['NORMAL'])):
        vertex(number, pos, normal)


# Additional illustrative Edge function tabs and rear paddles. Keep the same
# underlying body and common input groups. Solo controls have no new bindings.
def tab(part, center, size, slope):
    start = len(vertices)
    for row in range(11):
        v = (row/10 - 0.5)*math.pi
        for col in range(24):
            u = col * math.pi / 12
            unit = (math.cos(v)*math.cos(u), math.cos(v)*math.sin(u), math.sin(v))
            pos = [s*math.copysign(abs(x)**0.54, x) for s, x in zip(size, unit)]
            grad = [math.copysign(abs(x)**1.46, x)/s for s, x in zip(size, unit)]
            pos[0] += slope * pos[1]
            grad[1] -= slope * grad[0]
            vertex(part, [a+b for a, b in zip(center, pos)], [g/math.hypot(*grad) for g in grad])
            if row:
                a = start + (row-1)*24 + col
                b = start + (row-1)*24 + (col+1) % 24
                indices.extend([a, b, a+24, b, b+24, a+24])


for sign in [-1, 1]:
    tab(84, (sign*.834, 0, .546), (.37, .37, .061), 0)  # Dark stick recess
    tab(82, (sign*.834, -.463, .50), (.133, .183, .075), 0)
    tab(83, (sign*1.235, .075, -.775), (.142, .458, .10), sign*.42)
header = struct.pack('<4sII4x', b'SC01', len(vertices), len(indices))
output = Path(__file__).resolve().parents[1]/'Sources/SenseControl/Controller3D/Pad.bin'
output.write_bytes(header + b''.join(vertices) + struct.pack(f'<{len(indices)}H', *indices))

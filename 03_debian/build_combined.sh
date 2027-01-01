#!/bin/bash
set -u
RFS=/tmp/ns2_rfs
umount $RFS 2>/dev/null
mount -o rw /dev/sdd2 $RFS || { echo "MOUNT FAIL"; exit 1; }

echo "=== building combined uImage (zImage + kirkwood-ns2.dtb) ==="
python3 - <<'PY'
import struct, zlib
z   = open('/tmp/ns2_rfs/boot/zImage-6.5.7-kirkwood-tld-1','rb').read()
dtb = open('/tmp/ns2_rfs/boot/dts/kirkwood-ns2.dtb','rb').read()
hdr = bytearray(open('/tmp/ns2_rfs/boot/uImage','rb').read(64))
payload = z + dtb
assert len(payload) % 4 == 0, "payload not 4-aligned"
struct.pack_into('>I', hdr, 12, len(payload))
hdr[4:8] = b'\x00\x00\x00\x00'
calc = zlib.crc32(bytes(hdr)) & 0xffffffff
struct.pack_into('>I', hdr, 4, calc)
img = bytes(hdr) + payload
open('/tmp/ns2_rfs/boot/uImage-ns2','wb').write(img)
print(f"  /boot/uImage-ns2: {len(img)} bytes (payload {len(payload)})")
print(f"  ih_size={len(payload)} hcrc={calc:#010x} magic={img[:4].hex()}")
with open('/dev/sdd10','wb') as f:
    f.write(img)
print("  wrote combined image to /dev/sdd10")
PY

echo "=== verify sdd10 ==="
sync
blockdev --flushbufs /dev/sdd10 2>/dev/null || sync
python3 - <<'PY'
import struct, zlib
d = open('/dev/sdd10','rb').read(64)
magic, = struct.unpack('>I', d[:4])
hcrc_stored, = struct.unpack('>I', d[4:8])
size, = struct.unpack('>I', d[12:16])
hdr = bytearray(d); hdr[4:8] = b'\x00\x00\x00\x00'
calc = zlib.crc32(bytes(hdr)) & 0xffffffff
print(f"  magic={magic:#010x} (want 0x27051956)")
print(f"  hcrc stored={hcrc_stored:#010x} calc={calc:#010x} match={hcrc_stored==calc}")
print(f"  ih_size={size}")
print(f"  name={d[32:64]}")
PY

sync
umount $RFS && echo "UNMOUNTED"
echo DONE
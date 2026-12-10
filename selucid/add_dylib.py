#!/usr/bin/env python3
"""Makes a program load one more library at start: add_dylib.py <program> <library path as the program sees it>

Selucid.app's program is Moonlight's, used as released; this is how Selucid's own side
(libSelucidCore.dylib) gets into it without building Moonlight from source. A "load this library"
entry is added to the program's list of load commands, in the empty space that follows the list.
The program must be a thin 64-bit Mach-O with its signature removed (codesign --remove-signature);
it is signed again afterwards (build.sh).
"""
import struct
import sys

LC_SEGMENT_64, LC_LOAD_DYLIB, LC_CODE_SIGNATURE = 0x19, 0xC, 0x1D

path, name = sys.argv[1], sys.argv[2]
data = bytearray(open(path, 'rb').read())
magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from('<IiiIIIII', data, 0)
if magic != 0xFEEDFACF:
    sys.exit(f"{path}: not a thin 64-bit Mach-O program")

off, first_content = 32, len(data)
for _ in range(ncmds):
    cmd, size = struct.unpack_from('<II', data, off)
    if cmd == LC_CODE_SIGNATURE:
        sys.exit(f"{path}: still signed (run codesign --remove-signature first)")
    if cmd == LC_LOAD_DYLIB:
        name_off = struct.unpack_from('<I', data, off + 8)[0]
        if data[off + name_off:off + size].split(b'\0')[0].decode() == name:
            print(f"{path}: already loads {name}")
            sys.exit(0)
    if cmd == LC_SEGMENT_64:
        nsects = struct.unpack_from('<I', data, off + 64)[0]
        for i in range(nsects):
            sect = off + 72 + i * 80
            sect_off = struct.unpack_from('<I', data, sect + 48)[0]
            if sect_off:
                first_content = min(first_content, sect_off)
    off += size

raw = name.encode() + b'\0'
cmdsize = (24 + len(raw) + 7) & ~7
end = 32 + sizeofcmds
if end + cmdsize > first_content or any(data[end:end + cmdsize]):
    sys.exit(f"{path}: no room left for another load command")
command = struct.pack('<IIIIII', LC_LOAD_DYLIB, cmdsize, 24, 2, 0x10000, 0x10000) + raw
data[end:end + cmdsize] = command.ljust(cmdsize, b'\0')
struct.pack_into('<II', data, 16, ncmds + 1, sizeofcmds + cmdsize)
open(path, 'wb').write(data)
print(f"{path}: now loads {name}")

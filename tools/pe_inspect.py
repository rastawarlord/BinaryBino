# Read-only PE inspector: prints headers, sections and per-section entropy. Never executes the file.
import math, struct, sys, collections

def entropy(b):
    # Shannon entropy in bits per byte over a byte string.
    if not b:
        return 0.0
    n = len(b)
    return -sum((c / n) * math.log2(c / n) for c in collections.Counter(b).values())

path = sys.argv[1]
data = open(path, "rb").read()
# The DOS header stores the offset of the PE header at 0x3C.
e_lfanew = struct.unpack_from("<I", data, 0x3C)[0]
assert data[e_lfanew:e_lfanew + 4] == b"PE\0\0", "not a PE file"
# COFF file header: machine, section count, timestamp, symbol info, optional header size, characteristics.
machine, nsec, ts, _, _, optsz, chars = struct.unpack_from("<HHIIIHH", data, e_lfanew + 4)
# The optional header magic tells us PE32 (0x10B) or PE32+ (0x20B, 64-bit).
magic = struct.unpack_from("<H", data, e_lfanew + 24)[0]
pe_kind = {0x10B: "PE32 (32-bit)", 0x20B: "PE32+ (64-bit)"}.get(magic, hex(magic))
ep = struct.unpack_from("<I", data, e_lfanew + 24 + 16)[0]
subsystem = struct.unpack_from("<H", data, e_lfanew + 24 + 68)[0]
subsys = {2: "GUI", 3: "console"}.get(subsystem, str(subsystem))
print(f"machine=0x{machine:04X} kind={pe_kind} subsystem={subsys} entry_rva=0x{ep:X} sections={nsec}")
print(f"timestamp={ts} (unix seconds)  characteristics=0x{chars:04X}")
# Section table starts right after the optional header.
sec = e_lfanew + 24 + optsz
print(f"{'name':10}{'virt_size':>11}{'raw_size':>10}{'raw_ptr':>10}{'entropy':>9}  flags")
for i in range(nsec):
    name, vsize, vaddr, rsize, rptr, _, _, _, _, flags = struct.unpack_from("<8sIIIIIIHHI", data, sec + i * 40)
    name = name.rstrip(b"\0").decode("latin-1")
    body = data[rptr:rptr + rsize]
    x = "X" if flags & 0x20000000 else "-"
    w = "W" if flags & 0x80000000 else "-"
    r = "R" if flags & 0x40000000 else "-"
    print(f"{name:10}{vsize:>11}{rsize:>10}{rptr:>10}{entropy(body):>9.3f}  {r}{w}{x}")

import base64, sys
sys.stdout.reconfigure(encoding='utf-8')
hex32 = b"0123456789abcdef0123456789abcdef"
decoded = bytearray([0x39])
decoded.extend(hex32)
decoded.extend(b"ZABCDEFGH")
raw = bytearray([0x91])
pe, po = 250, 85
for i, cur in enumerate(decoded):
    t = (cur + 21 + bin(i).count('1')) & 0xFF
    if i % 2 == 0:
        raw.append(t ^ pe); pe = raw[-1]
    else:
        raw.append(t ^ po); po = raw[-1]
assert len(raw) == 43
assert (raw[0] ^ raw[1] ^ raw[2]) == 0x36
seed = raw[41] ^ raw[42]
raw.extend(bytes(b ^ seed for b in b"app_v1"))
assert len(raw) == 49
fx = base64.b64encode(bytes(raw)).decode()
print(fx)
raw2 = base64.b64decode(fx)
tagLength = (raw2[0] ^ raw2[1] ^ raw2[2]) - 48
contentLength = len(raw2) - tagLength - 1
seed2 = raw2[len(raw2)-tagLength-2] ^ raw2[len(raw2)-tagLength-1]
tag = bytes(raw2[len(raw2)-tagLength+i] ^ seed2 for i in range(tagLength))
dec = bytearray()
pe2, po2 = 250, 85
for index, cur in enumerate(raw2[1:1+contentLength]):
    prev = pe2
    if index % 2 == 0: pe2 = cur
    else: prev = po2; po2 = cur
    dec.append(((prev ^ cur) - 21 - bin(index).count('1')) & 0xFF)
assert tag == b"app_v1", tag
assert dec[0] == 0x39
assert bytes(dec[1:33]) == hex32
print('ALL CHECKS PASS')

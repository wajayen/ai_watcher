import base64, sys
sys.stdout.reconfigure(encoding='utf-8')
fx = "kbQT81q6EfZfuxDraZIS7mySK9phkC3dYpMywki4NMVLuTrhYLs85mO4A+Dx8d73sA=="
raw = base64.b64decode(fx)
tagLength = (raw[0] ^ raw[1] ^ raw[2]) - 48
contentLength = len(raw) - tagLength - 1
seed = raw[len(raw)-tagLength-2] ^ raw[len(raw)-tagLength-1]
tag = bytes(raw[len(raw)-tagLength+i] ^ seed for i in range(tagLength))
dec = bytearray()
pe, po = 250, 85
for index, cur in enumerate(raw[1:1+contentLength]):
    prev = pe
    if index % 2 == 0: pe = cur
    else: prev = po; po = cur
    dec.append(((prev ^ cur) - 21 - bin(index).count('1')) & 0xFF)
assert tag == b"app_v1", tag
assert dec[0] == 0x39
assert bytes(dec[1:33]) == b"0123456789abcdef0123456789abcdef"
key = bytes.fromhex(dec[1:33].decode())
assert len(key) == 16
print('ALL CHECKS PASS, key =', key.hex())

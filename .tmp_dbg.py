import base64, sys
sys.stdout.reconfigure(encoding='utf-8')
fx = "kbQTfnl4eX96eHlnQUAaHh0YIi56e35+e3tmZkJDHR8cGBQ+ABseHhsbJl9OTmFIDw=="
raw = base64.b64decode(fx)
print('raw hex:', raw.hex())
tagLength = (raw[0] ^ raw[1] ^ raw[2]) - 48
contentLength = len(raw) - tagLength - 1
seed = raw[len(raw)-tagLength-2] ^ raw[len(raw)-tagLength-1]
tag = bytes(raw[len(raw)-tagLength+i] ^ seed for i in range(tagLength))
print('tagLength', tagLength, 'contentLength', contentLength, 'seed', hex(seed), 'tag', tag)
dec = bytearray()
pe, po = 250, 85
for index, cur in enumerate(raw[1:1+contentLength]):
    prev = pe
    if index % 2 == 0: pe = cur
    else: prev = po; po = cur
    dec.append(((prev ^ cur) - 21 - bin(index).count('1')) & 0xFF)
print('dec len', len(dec))
print('pad', dec[0], chr(dec[0]))
print('hex32:', bytes(dec[1:33]))
print('tail:', bytes(dec[33:]))

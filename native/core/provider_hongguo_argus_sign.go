package core

import (
	"crypto/aes"
	"crypto/md5"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"math/bits"
	"net/url"
	"strings"
)

// 紅果「真實播放簽名」551 Argus + Ladon（移植自 kuoluoss/zhenguojian 0.7.19，
// 演算法上游為 sunnysky123/hongguo-web playback-sign.js 與 N3urda/hongguoTV Argus.kt）。
//
// 背景：舊 x-argus / x-ladon 只是時間戳佔位，紅果收緊後播放接口對佔位簽名
// 一律回 HTTP 200 + 0 字節；真實 Simon(AES-128-CBC) Argus + md5 34 輪 Ladon
// 才是上游驗的簽名。query 必須與發出的字節完全一致，簽名對字節級敏感。

const (
	hongguoArgusLicenseID = uint64(1611921764)
	hongguoArgusSigKeyHex = "fc78e0a9657a0c748ce51559903ccf03510e51d3cff232d71343e88a321c5304"
	hongguoArgusAESKeyHex = "d31e3718288a1027baab59f146a09a9c"
	hongguoArgusAESIVHex  = "ea180a0336ed352fcd24e4d50018ae54"
	hongguoArgusMagicHex  = "f2f7fcfff2f7fcff"
	hongguoArgusTailHex   = "eafb2cfe8568519154"
)

const hongguoSimonC uint64 = 0x3dc94c3a046d678b

func hongguoArgusPad16(data []byte) []byte {
	padding := 16 - len(data)%16
	out := make([]byte, len(data)+padding)
	copy(out, data)
	for index := len(data); index < len(out); index++ {
		out[index] = byte(padding)
	}
	return out
}

func hongguoArgusSM3Sum(data []byte) []byte {
	sum := hongguoSM3(data)
	return sum[:]
}

type hongguoArgusProtoBuf struct{ parts []byte }

func (p *hongguoArgusProtoBuf) putVarint(tag int, value uint64) *hongguoArgusProtoBuf {
	p.parts = append(p.parts, hongguoArgusVarint(uint64(tag)<<3)...)
	p.parts = append(p.parts, hongguoArgusVarint(value)...)
	return p
}

func (p *hongguoArgusProtoBuf) putBytes(tag int, value []byte) *hongguoArgusProtoBuf {
	p.parts = append(p.parts, hongguoArgusVarint(uint64(tag)<<3|2)...)
	p.parts = append(p.parts, hongguoArgusVarint(uint64(len(value)))...)
	p.parts = append(p.parts, value...)
	return p
}

func (p *hongguoArgusProtoBuf) putUtf8(tag int, value string) *hongguoArgusProtoBuf {
	return p.putBytes(tag, []byte(value))
}

func (p *hongguoArgusProtoBuf) putProtobuf(tag int, value *hongguoArgusProtoBuf) *hongguoArgusProtoBuf {
	return p.putBytes(tag, value.parts)
}

func (p *hongguoArgusProtoBuf) toBuf() []byte { return p.parts }

func hongguoArgusVarint(value uint64) []byte {
	n := uint64(uint32(value))
	var out []byte
	for n >= 0x80 {
		out = append(out, byte(n&0x7f)|0x80)
		n >>= 7
	}
	return append(out, byte(n))
}

func hongguoArgusKeyExpansion(key [4]uint64) [72]uint64 {
	var expanded [72]uint64
	copy(expanded[:4], key[:])
	for i := 4; i < 72; i++ {
		tmp := bits.RotateLeft64(expanded[i-1], -3) ^ expanded[i-3]
		tmp ^= bits.RotateLeft64(tmp, -1)
		bit := (hongguoSimonC >> uint((i-4)%62)) & 1
		expanded[i] = ^expanded[i-4] ^ tmp ^ bit ^ 3
	}
	return expanded
}

func hongguoArgusEncrypt(left, right uint64, roundKeys *[72]uint64) (uint64, uint64) {
	x, y := left, right
	for _, roundKey := range roundKeys {
		previous := y
		y = x ^ (bits.RotateLeft64(y, 1) & bits.RotateLeft64(y, 8)) ^ bits.RotateLeft64(y, 2) ^ roundKey
		x = previous
	}
	return x, y
}

func hongguoArgusBodyHash(stubHex string) []byte {
	var data []byte
	if stubHex != "" {
		if decoded, err := hex.DecodeString(stubHex); err == nil {
			data = decoded
		}
	} else {
		data = make([]byte, 16)
	}
	return hongguoArgusSM3Sum(data)[:6]
}

func hongguoArgusQueryHash(query string) []byte {
	var data []byte
	if query != "" {
		data = []byte(query)
	} else {
		data = make([]byte, 16)
	}
	return hongguoArgusSM3Sum(data)[:6]
}

func hongguoArgusMD5Hex(data []byte) string {
	sum := md5.Sum(data)
	return hex.EncodeToString(sum[:])
}

func hongguoArgusSign(query, stubHex string, ts int64, aid uint64, deviceID, installID string, randField int32) (string, error) {
	bean := &hongguoArgusProtoBuf{}
	bean.putVarint(1, 1077940818).putVarint(2, 2).putVarint(3, uint64(uint32(randField)))
	aidValue := aid
	if aidValue == 0 {
		aidValue = 1967
	}
	versionName := hongguoArgusQueryParam(query, "version_name")
	bean.putUtf8(4, fmt.Sprintf("%d", aidValue)).
		putUtf8(5, deviceID).
		putUtf8(6, fmt.Sprintf("%d", hongguoArgusLicenseID)).
		putUtf8(7, versionName).
		putUtf8(8, "v04.04.05-ov-android").
		putVarint(9, 134744640).
		putBytes(10, make([]byte, 8)).
		putVarint(11, 0).
		putVarint(12, uint64(ts)<<1).
		putBytes(13, hongguoArgusBodyHash(stubHex)).
		putBytes(14, hongguoArgusQueryHash(query))
	nested15 := &hongguoArgusProtoBuf{}
	nested15.putVarint(1, 1).putVarint(2, 1).putVarint(3, 1).putVarint(7, 0xc792eccc)
	bean.putProtobuf(15, nested15)
	bean.putUtf8(16, installID).putUtf8(20, "none").putVarint(21, 738)
	nested23 := &hongguoArgusProtoBuf{}
	nested23.putUtf8(1, "NX551J").putVarint(2, 8196).putVarint(4, 0x80e0d800)
	bean.putProtobuf(23, nested23)
	bean.putVarint(25, 2)

	protobuf := hongguoArgusPad16(bean.toBuf())
	keyBytes, err := hex.DecodeString(hongguoArgusSigKeyHex)
	if err != nil || len(keyBytes) != 32 {
		return "", fmt.Errorf("播放簽名密鑰無效")
	}
	var key [4]uint64
	for index := 0; index < 4; index++ {
		key[index] = binary.LittleEndian.Uint64(keyBytes[index*8:])
	}
	roundKeys := hongguoArgusKeyExpansion(key)

	blocks := make([]byte, 0, len(protobuf))
	for at := 0; at < len(protobuf); at += 16 {
		left := binary.LittleEndian.Uint64(protobuf[at:])
		right := binary.LittleEndian.Uint64(protobuf[at+8:])
		encLeft, encRight := hongguoArgusEncrypt(left, right, &roundKeys)
		var block [16]byte
		binary.LittleEndian.PutUint64(block[0:], encLeft)
		binary.LittleEndian.PutUint64(block[8:], encRight)
		blocks = append(blocks, block[:]...)
	}

	magic, _ := hex.DecodeString(hongguoArgusMagicHex)
	tail, _ := hex.DecodeString(hongguoArgusTailHex)
	framed := make([]byte, 0, len(magic)+len(blocks)+len(tail))
	framed = append(framed, magic...)
	framed = append(framed, blocks...)
	framed = append(framed, tail...)
	for index := 8; index < len(framed); index++ {
		framed[index] ^= magic[index%8]
	}
	for left, right := 0, len(framed)-1; left < right; left, right = left+1, right-1 {
		framed[left], framed[right] = framed[right], framed[left]
	}
	padded := hongguoArgusPad16(append(framed, []byte("ao")...))

	aesKey, _ := hex.DecodeString(hongguoArgusAESKeyHex)
	aesIV, _ := hex.DecodeString(hongguoArgusAESIVHex)
	block, err := aes.NewCipher(aesKey)
	if err != nil {
		return "", err
	}
	encrypted := make([]byte, len(padded))
	previous := aesIV
	for at := 0; at < len(padded); at += 16 {
		chunk := make([]byte, 16)
		for index := 0; index < 16; index++ {
			chunk[index] = padded[at+index] ^ previous[index]
		}
		block.Encrypt(encrypted[at:at+16], chunk)
		previous = encrypted[at : at+16]
	}
	prefix, _ := hex.DecodeString("f281")
	return base64.StdEncoding.EncodeToString(append(prefix, encrypted...)), nil
}

func hongguoArgusLadon(ts int64, licenseID uint64, aid uint64, randomBytes []byte) (string, error) {
	if len(randomBytes) != 4 {
		return "", fmt.Errorf("Ladon 隨機字節長度必須為 4")
	}
	aidText := fmt.Sprintf("%d", aid)
	digestHex := hongguoArgusMD5Hex(append(append([]byte{}, randomBytes...), []byte(aidText)...))
	ascii := []byte(digestHex)
	var words [4]uint64
	for index := 0; index < 4; index++ {
		words[index] = binary.LittleEndian.Uint64(ascii[index*8:])
	}
	table := make([]uint64, 0, 40)
	table = append(table, words[0])
	queue := []uint64{words[2], words[3]}
	b0, b8 := words[0], words[1]
	for i := 0; i < 34; i++ {
		x8 := (bits.RotateLeft64(b8, -8) + b0) ^ uint64(i)
		queue = append(queue, x8)
		x8 ^= bits.RotateLeft64(b0, 3)
		table = append(table, x8)
		b0 = x8
		b8 = queue[0]
		queue = queue[1:]
	}
	input := hongguoArgusPad16([]byte(fmt.Sprintf("%d-%d-%s", ts, licenseID, aidText)))
	out := make([]byte, len(input))
	for at := 0; at < len(input); at += 16 {
		a := binary.LittleEndian.Uint64(input[at:])
		b := binary.LittleEndian.Uint64(input[at+8:])
		for i := 0; i < 34; i++ {
			b = table[i] ^ (a + bits.RotateLeft64(b, -8))
			a = b ^ bits.RotateLeft64(a, 3)
		}
		binary.LittleEndian.PutUint64(out[at:], a)
		binary.LittleEndian.PutUint64(out[at+8:], b)
	}
	return base64.StdEncoding.EncodeToString(append(append([]byte{}, randomBytes...), out...)), nil
}

func hongguoArgusPlaybackHeaders(query string, body []byte, ts int64) (map[string]string, error) {
	aid := uint64(1967)
	if raw := hongguoArgusQueryParam(query, "aid"); raw != "" {
		var parsed uint64
		if _, err := fmt.Sscanf(strings.TrimSpace(raw), "%d", &parsed); err == nil && parsed > 0 {
			aid = parsed
		}
	}
	stub := ""
	if len(body) > 0 {
		stub = hongguoArgusMD5Hex(body)
	}
	randFieldBytes := make([]byte, 4)
	if _, err := rand.Read(randFieldBytes); err != nil {
		return nil, err
	}
	randField := int32(binary.LittleEndian.Uint32(randFieldBytes))
	ladonRandom := make([]byte, 4)
	if _, err := rand.Read(ladonRandom); err != nil {
		return nil, err
	}
	deviceID := hongguoArgusQueryParam(query, "device_id")
	argus, err := hongguoArgusSign(query, stub, ts, aid, deviceID, "", randField)
	if err != nil {
		return nil, err
	}
	ladon, err := hongguoArgusLadon(ts, hongguoArgusLicenseID, aid, ladonRandom)
	if err != nil {
		return nil, err
	}
	headers := map[string]string{
		"x-ss-req-ticket": fmt.Sprintf("%d", ts*1000),
		"x-khronos":       fmt.Sprintf("%d", ts),
		"x-ladon":         ladon,
		"x-argus":         argus,
	}
	if stub != "" {
		headers["x-ss-stub"] = stub
	}
	return headers, nil
}

func hongguoArgusQueryParam(query, name string) string {
	if query == "" {
		return ""
	}
	for _, part := range strings.Split(query, "&") {
		at := strings.Index(part, "=")
		key := part
		value := ""
		if at >= 0 {
			key = part[:at]
			value = part[at+1:]
		}
		if decoded, err := url.QueryUnescape(key); err == nil {
			key = decoded
		}
		if key != name {
			continue
		}
		if decoded, err := url.QueryUnescape(value); err == nil {
			return decoded
		}
		return value
	}
	return ""
}

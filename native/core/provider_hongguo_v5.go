package core

import (
	"bytes"
	"compress/gzip"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/md5"
	"crypto/rand"
	"crypto/sha512"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"math/bits"
	mathrand "math/rand"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const (
	hongguoV5MagicHex   = "2d4b4fca49750d433fb5ae2c226dcc56"
	hongguoV5SignKeyHex = "b23c2a470a20d105dc3f8c4438f8272ed46d6c89ffdcdedd5108698d26e9489d"
	hongguoV5SBoxHex    = "53290fe9e51f316f90f74a7e034d367784ab49237cd0135cdc632c322fd3be0e2624a417ecd9151a7ff64f60730a87f9445ec6ada2f865d22b696c4188f24c0df37b75510b939f6bc2fe6883e68bc8c722181ba0bdb08c9871b50c9a16b46eea8eed20ba4b8a14e0fcf1468dbbef05a93e5a9d7dcf06898635c1fd99f5de287a80c594daaab19b6279fbd75070cb52eb2555c456e39e7839853874e2f0013ac0b64742d8ca10e4b79c955de8b843ce4ed464a6a72ed508091c92e7b3eedd1e1dd12afac321618fa3d65f9167c982f43d66a53c6a1997585b346dbf9672ff37cdbc073b2dae11453304df00815476b2a13fccdb30b957a8acafe127400248591238922563e36406d37a24100b7902a028044e218453c2a399199c9d13dc40c55ba67e502273850ebdc1a2e2188b8f2d9e3cb909b8c46a2a9f4a6dd93007eafa65b7b3a881aa908cc74f0ad76bbbb58617c37012ca05a469fd44e62eecf1e4272ce860c0ae5eadf99b20d8f0234174006f3f110d7657d01645d4eff8f71471cbfe1cb2f52648727bf3c9de55153e031b4d61757db63dbf7782eeafe9018a8891362fb14759ac32bab03b349aeb5a377c5156be4c8dfbe13a684bda39cf836697c894545fe0f2491acea9fc6252f4ff1e0fe72bd2df6e67a7f635e5bcc6d1a5dd951d89960887a18eb40c785cdb1f80ed42299333ab98cdd67f316cd54346585dccd759fb722789b08807cc0fda293f7e5e1819bb0353517020b31d3d00374952bea2c421e862040a9ec892a05b266b7a0d0cc316f483b81af39715657ffe32ad8de0c13077646035236ee5363e5f900e9a7cf850a81cd9960b6df73317226f99eaa6fff15cec34acb98246639b918ab2851466a7cdfc4ad1b52c2ae95a58d3734e47ddd5b7560193f644ef9c408b7dee39b4d6aabf4de761e3252d4c7ba3843187745d55e6a5db05d42b45caed43c0c5d0b64bfa9d94a4a9d8f2f0e1a108dcfd288fd2bc1fc7bd675412138169cb09249875ba3b68cfb11180afae104fc9789571c6dfce02413886796ae21e3c488cc21b9f423a066c2eabf98e2fdeeb5776e4f5d09a515ba58cbbab3e37b09fd4f6d9244df80512e84cd7956be301cf64f1429d58577cc241f3a2c655144f81aaf95a4e108da894b38970561ae9002619fbbac91fa922ed202bfc62cb08e0de2a7f3631435f8b47c8a3c563b4db4071ce74c46da6fa696a9e282d1e825d663b93bfd56c48dce1884bb10fccea063929f746443fd830a4232e53da21a1f2d1bdfebc3a02c10a1b8ad31d04fd616590d272ac737e98eb33af60528716bee78ec0ee8699031177277d9cff32542c67caf5f44591681335ae0e178f3409a7803db83892dde5b9b7f0c750e24aef077badd678a09b850b84ec1597e4963cb5e675df1c0d6fb618496ecd76c35c798325590c2fb27a5e"
	hongguoV5EnvVersion = "v04.10.03.04-bugfix"
	hongguoV5MlVersion  = "v04.10.03-ml-android"
	hongguoV5Aid        = "53290fe9e51f316f90f74a7e034d367784ab49237cd0135cdc632c322fd3be0e2624a417ecd9151a7ff64f60730a87f9445ec6ada2f865d22b696c4188f24c0df37b75510b939f6bc2fe6883e68bc8c722181ba0bdb08c9871b50c9a16b46eea8eed20ba4b8a14e0fcf1468dbbef05a93e5a9d7dcf06898635c1fd99f5de287a80c594daaab19b6279fbd75070cb52eb2555c456e39e7839853874e2f0013ac0b64742d8ca10e4b79c955de8b843ce4ed464a6a72ed508091c92e7b3eedd1e1dd12afac321618fa3d65f9167c982f43d66a53c6a1997585b346dbf9672ff37cdbc073b2dae11453304df00815476b2a13fccdb30b957a8acafe127400248591238922563e36406d37a24100b7902a028044e218453c2a399199c9d13dc40c55ba67e502273850ebdc1a2e2188b8f2d9e3cb909b8c46a2a9f4a6dd93007eafa65b7b3a881aa908cc74f0ad76bbbb58617c37012ca05a469fd44e62eecf1e4272ce860c0ae5eadf99b20d8f0234174006f3f110d7657d01645d4eff8f71471cbfe1cb2f52648727bf3c9de55153e031b4d61757db63dbf7782eeafe9018a8891362fb14759ac32bab03b349aeb5a377c5156be4c8dfbe13a684bda39cf836697c894545fe0f2491acea9fc6252f4ff1e0fe72bd2df6e67a7f635e5bcc6d1a5dd951d89960887a18eb40c785cdb1f80ed42299333ab98cdd67f316cd54346585dccd759fb722789b08807cc0fda293f7e5e1819bb0353517020b31d3d00374952bea2c421e862040a9ec892a05b266b7a0d0cc316f483b81af39715657ffe32ad8de0c13077646035236ee5363e5f900e9a7cf850a81cd9960b6df73317226f99eaa6fff15cec34acb98246639b918ab2851466a7cdfc4ad1b52c2ae95a58d3734e47ddd5b7560193f644ef9c408b7dee39b4d6aabf4de761e3252d4c7ba3843187745d55e6a5db05d42b45caed43c0c5d0b64bfa9d94a4a9d8f2f0e1a108dcfd288fd2bc1fc7bd675412138169cb09249875ba3b68cfb11180afae104fc9789571c6dfce02413886796ae21e3c488cc21b9f423a066c2eabf98e2fdeeb5776e4f5d09a515ba58cbbab3e37b09fd4f6d9244df80512e84cd7956be301cf64f1429d58577cc241f3a2c655144f81aaf95a4e108da894b38970561ae9002619fbbac91fa922ed202bfc62cb08e0de2a7f3631435f8b47c8a3c563b4db4071ce74c46da6fa696a9e282d1e825d663b93bfd56c48dce1884bb10fccea063929f746443fd830a4232e53da21a1f2d1bdfebc3a02c10a1b8ad31d04fd616590d272ac737e98eb33af60528716bee78ec0ee8699031177277d9cff32542c67caf5f44591681335ae0e178f3409a7803db83892dde5b9b7f0c750e24aef077badd678a09b850b84ec1597e4963cb5e675df1c0d6fb618496ecd76c35c798325590c2fb27a5e"
	hongguoV5Channel    = "update_64"
	hongguoV5OsVersion  = "16"
	hongguoV5DeviceType = "25053RT47C"
	hongguoV5Field21    = 312
	hongguoV5AppName    = "novelread"
	hongguoV5PlayerUA   = "com.phoenix.read/71532 (Linux; U; Android 9; SM-N9860; Build/PQ3A.190705.10241111;tt-ok/3.12.13.20)"
	hongguoV5Brand      = "HONOR"
	hongguoV5NoPerm     = "!noperm!"
	hongguoV5JsonExtra  = `{"cmr":16777216,"cmr2":16777216,"un_h":11,"vpn":0,"kd":0,"dyn":"","do":1,"tk":true}`
)

var hongguoV5HashTableHex = [64]string{
	"0xebb64faf", "0x7aadcc2", "0xcf3187bf", "0xe01138ff", "0x6d0bfcff", "0x5a30a3be",
	"0xb41ad638", "0x34180eb8", "0xf233eb6f", "0xb1a584cc", "0xccc30dc7", "0x47d1db51",
	"0xd55653de", "0x70a84fa1", "0x57473c12", "0xf76f0288", "0x2c077f0a", "0xda0dcad0",
	"0xfbb86f6c", "0xfdc4cf00", "0x688a020d", "0xe676c6a6", "0x8cd6338b", "0x1a3c8d0e",
	"0xcce8b06b", "0x6ad0ed0b", "0xa0522717", "0xdc71ac83", "0x2285db71", "0xd5b4dda6",
	"0x736f8650", "0x6560306c", "0x617ce2a6", "0xe423417e", "0xa40e143", "0x544e4032",
	"0x88dffb2a", "0x716c1ae0", "0x4c467a88", "0x5b23bb3", "0xe1d0b866", "0xbaa3dcb8",
	"0xae3374d3", "0xc3381a50", "0x1702f75b", "0xfe6da368", "0xf0b4cf48", "0x4e0ffbb8",
	"0x72aad10d", "0x26c53a3d", "0xf2bce0f6", "0xb4557581", "0x4a257fdd", "0x8c3182a2",
	"0xab0b3b86", "0x3d5dfb14", "0x4f103634", "0xd37b52d7", "0x444eff16", "0xeb0a33d1",
	"0x6ca86f6e", "0x284ba7", "0x8387cfa", "0x5fb37586",
}

var hongguoV5CarrierCon = [4][4]int{{2, 0, 3, 1}, {1, 3, 2, 0}, {3, 2, 1, 0}, {2, 3, 1, 0}}

var hongguoV5CarrierOrder = [4][16]int{
	{0, 9, 14, 15, 4, 13, 2, 7, 8, 1, 6, 3, 12, 5, 10, 11},
	{0, 9, 14, 11, 4, 13, 2, 3, 8, 1, 6, 15, 12, 5, 10, 7},
	{0, 9, 14, 3, 4, 13, 2, 15, 8, 1, 6, 11, 12, 5, 10, 7},
	{0, 9, 14, 15, 4, 13, 2, 3, 8, 1, 6, 11, 12, 5, 10, 7},
}

var hongguoV5CarrierInitial = [4]uint32{0xbbb5de72, 0xd4638d5b, 0x92a5f73b, 0x89f8a1c9}

type hongguoV5Identity struct {
	DeviceID    string
	InstallID   string
	VersionName string
	VersionCode string
}

func hongguoV5SBox() [1024]byte {
	raw, err := hexDecode(hongguoV5SBoxHex)
	if err != nil || len(raw) != 1024 {
		panic(err)
	}
	var box [1024]byte
	copy(box[:], raw)
	return box
}

func hongguoV5Table() [64]uint32 {
	var table [64]uint32
	for i, text := range hongguoV5HashTableHex {
		value, err := strconv.ParseUint(text[2:], 16, 32)
		if err != nil {
			panic(err)
		}
		table[i] = uint32(value)
	}
	return table
}

func hexDecode(text string) ([]byte, error) {
	out := make([]byte, len(text)/2)
	for i := 0; i < len(out); i++ {
		out[i] = hexNibble(text[2*i])<<4 | hexNibble(text[2*i+1])
	}
	return out, nil
}

func hexNibble(c byte) byte {
	switch {
	case c >= '0' && c <= '9':
		return c - '0'
	case c >= 'a' && c <= 'f':
		return c - 'a' + 10
	case c >= 'A' && c <= 'F':
		return c - 'A' + 10
	}
	panic(fmt.Errorf("invalid hex nibble %q", c))
}

func hongguoV5Le32(value uint32) []byte {
	out := make([]byte, 4)
	binary.LittleEndian.PutUint32(out, value)
	return out
}

func hongguoV5Xor(a, b []byte) []byte {
	out := make([]byte, len(a))
	for i := range out {
		out[i] = a[i] ^ b[i]
	}
	return out
}

func hongguoV5Varint(value uint64) []byte {
	return binary.AppendUvarint(nil, value)
}

type hongguoV5Proto struct{ buf []byte }

func (p *hongguoV5Proto) sint(tag int, value int64) {
	p.buf = binary.AppendUvarint(p.buf, uint64(tag*8))
	encoded := uint64(value)
	if value < 0 {
		encoded = uint64(-value*2 - 1)
	}
	p.buf = binary.AppendUvarint(p.buf, encoded)
}

func (p *hongguoV5Proto) bytesField(tag int, value []byte) {
	if len(value) == 0 {
		return
	}
	p.buf = binary.AppendUvarint(p.buf, uint64(tag*8+2))
	p.buf = binary.AppendUvarint(p.buf, uint64(len(value)))
	p.buf = append(p.buf, value...)
}

func (p *hongguoV5Proto) nested(tag int, inner []byte) {
	p.buf = binary.AppendUvarint(p.buf, uint64(tag*8+2))
	p.buf = binary.AppendUvarint(p.buf, uint64(len(inner)))
	p.buf = append(p.buf, inner...)
}

func (p *hongguoV5Proto) floatField(tag int, value float32) {
	p.buf = binary.AppendUvarint(p.buf, uint64(tag*8+5))
	var tmp [4]byte
	binary.LittleEndian.PutUint32(tmp[:], math.Float32bits(value))
	p.buf = append(p.buf, tmp[:]...)
}

func hongguoV5GetIv(initial uint32, data []byte) uint32 {
	value := initial
	for i := range data {
		if i%2 == 0 {
			value = (value >> 4) ^ value ^ (value << 6) ^ uint32(data[i])
		} else {
			value = ^((value >> 7) ^ value ^ (uint32(data[i]) | (value << 12)))
		}
	}
	return value
}

func hongguoV5Branch(query, body []byte, ts uint32) uint32 {
	return hongguoV5GetIv(hongguoV5GetIv(hongguoV5GetIv(0x20230928, query), body), hongguoV5Le32(ts)) & 15
}

func hongguoV5SumMd5(data []byte) uint32 {
	check := uint32(0x20220420)
	for i := 0; i < 12; i++ {
		temp := (check >> uint(3+5*(i%2))) ^ check
		var mixed uint32
		if i%2 == 0 {
			mixed = uint32(data[i]) ^ (check << 7)
		} else {
			mixed = ^(uint32(data[i]) | (check << 11))
		}
		check = mixed ^ temp
	}
	return (check | 4) ^ 0x1000000
}

func hongguoV5HashF13(query, body []byte, ts uint32) ([]byte, error) {
	if hongguoV5Branch(query, body, ts) != 12 {
		return nil, errors.New("红果 V5 分支不為 12")
	}
	seed := uint32(0x9d4a97c2)
	count := seed + ts
	table := hongguoV5Table()
	for i := range table {
		table[i] = bits.RotateLeft32(table[i], -int(count+1))
	}
	shift := uint((count + 2) & 7)
	pad := []byte{0xfa, 0x45, 0x61, 0xd7}
	for i := range pad {
		pad[i] = byte((uint32(pad[i]) | (uint32(pad[i]) << 8)) >> shift & 255)
	}
	data := append(append(append(append(append([]byte(nil), query...), body...), hongguoV5Le32(ts)...), pad...), 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0xa0)
	schedule := make([]uint32, 0, (len(data)+3)/4+112)
	for i := 0; i+4 <= len(data); i += 4 {
		schedule = append(schedule, binary.BigEndian.Uint32(data[i:]))
	}
	for i := 0; i < 112; i++ {
		x, y := schedule[i+1], schedule[i+14]
		next := schedule[i] + schedule[i+9] +
			(bits.RotateLeft32(x, 14) ^ bits.RotateLeft32(x, 25) ^ (x >> 3)) +
			(bits.RotateLeft32(y, 13) ^ bits.RotateLeft32(y, 15) ^ (y >> 10))
		schedule = append(schedule, next)
	}
	initial := [8]uint32{0x7aba4fc8, 0x67166507, 0x6403fa00, 0x340f512f, 984304912, 3005047866, 2874125293, 2152413264}
	var state [8]uint32
	for i := range initial {
		state[i] = bits.RotateLeft32(initial[i], -int(count))
	}
	for i := 0; i < 96; i++ {
		base := seed + uint32(i)
		n1 := ((state[4] ^ state[0]) & state[1]) ^ state[4]
		n2 := bits.RotateLeft32(state[1], 26) ^ bits.RotateLeft32(state[1], 21) ^ bits.RotateLeft32(state[1], 7)
		n4 := schedule[base&127] + n1 + n2 + table[base&63] + state[6]
		n5 := bits.RotateLeft32(state[3], 30) ^ bits.RotateLeft32(state[3], 19) ^ bits.RotateLeft32(state[3], 10)
		n6 := (state[3] & state[5]) | ((state[3] | state[5]) & state[2])
		old := state[7]
		copy(state[:7], state[1:])
		state[7] = n5 + n6 + n4
		state[0] = old + n4
	}
	output := make([]byte, 32)
	for i := 0; i < 8; i++ {
		binary.BigEndian.PutUint32(output[i*4:], state[i]+initial[i])
	}
	folded := hongguoV5Xor(output[:16], output[16:])
	tail := hongguoV5Le32(hongguoV5SumMd5(folded) | 0x20)
	return append(folded, tail...), nil
}

type hongguoV5Carrier struct {
	box   [256]byte
	con   [4]int
	order [16]int
	keys  [12][4]byte
}

func newHongguoV5Carrier(key []byte, ts uint32) hongguoV5Carrier {
	word := ts & 3
	box := hongguoV5SBox()
	var slice256 [256]byte
	copy(slice256[:], box[word*256:word*256+256])
	c := hongguoV5Carrier{box: slice256, con: hongguoV5CarrierCon[word], order: hongguoV5CarrierOrder[word]}
	initial := hongguoV5CarrierInitial[word]
	var expanded [48]byte
	for i := 0; i < 4; i++ {
		words := hongguoV5Le32(initial)
		copy(expanded[i*4:], hongguoV5Xor(words, key))
	}
	rounds := uint32(8)
	for i := 4; i < 12; i++ {
		at := 4 * (i - 1)
		a, b, cc, d := expanded[at], expanded[at+1], expanded[at+2], expanded[at+3]
		if i%4 == 0 {
			temp := byte(initial>>uint(rounds&24)) ^ c.box[b]
			b, cc, d, a = c.box[cc], c.box[d], c.box[a], temp
		}
		rounds += 2
		expanded[at+4] = a ^ expanded[at-12]
		expanded[at+5] = b ^ expanded[at-11]
		expanded[at+6] = cc ^ expanded[at-10]
		expanded[at+7] = d ^ expanded[at-9]
	}
	for i := 0; i < 12; i++ {
		copy(c.keys[i][:], expanded[i*4:])
	}
	return c
}

func (c hongguoV5Carrier) add(offset int, rows *[4][4]byte) {
	for i := 0; i < 4; i++ {
		for j := 0; j < 4; j++ {
			rows[i][j] ^= c.keys[offset+i][c.con[j]]
		}
	}
}

func (c hongguoV5Carrier) block(value []byte) []byte {
	var rows [4][4]byte
	for i := 0; i < 4; i++ {
		copy(rows[i][:], value[i*4:])
	}
	c.add(0, &rows)
	var before [4][4]byte
	for round := 1; round <= 2; round++ {
		for i := 0; i < 4; i++ {
			for j := 0; j < 4; j++ {
				before[i][j] = c.box[rows[i][j]]
			}
		}
		var flat [16]byte
		for m := 0; m < 4; m++ {
			copy(flat[m*4:], before[c.con[m]][:])
		}
		for i := 0; i < 4; i++ {
			for j := 0; j < 4; j++ {
				rows[i][j] = flat[c.order[i*4+j]]
			}
		}
		if round == 1 {
			var mixed [4][4]byte
			for i := 0; i < 4; i++ {
				for j := 0; j < 4; j++ {
					mixed[i][j] = rows[i][c.con[j]]
				}
			}
			for i := 0; i < 4; i++ {
				t := mixed[0][i] ^ mixed[1][i] ^ mixed[2][i] ^ mixed[3][i]
				u := mixed[0][i]
				mixed[0][i] ^= t ^ hongguoV5Xt(mixed[0][i]^mixed[1][i])
				mixed[1][i] ^= t ^ hongguoV5Xt(mixed[1][i]^mixed[2][i])
				mixed[2][i] ^= t ^ hongguoV5Xt(mixed[2][i]^mixed[3][i])
				mixed[3][i] ^= t ^ hongguoV5Xt(mixed[3][i]^u)
			}
			rows = mixed
		}
		c.add(round*4, &rows)
	}
	for i := 0; i < 4; i++ {
		for j := 0; j < 4; j++ {
			rows[i][j] ^= c.keys[4+i][j]
		}
	}
	out := make([]byte, 16)
	for i := 0; i < 4; i++ {
		copy(out[i*4:], rows[i][:])
	}
	return out
}

func hongguoV5Xt(x byte) byte {
	if x&0x80 != 0 {
		return (x << 1) ^ 0x1b
	}
	return x << 1
}

func (c hongguoV5Carrier) encrypt(source, iv []byte) ([]byte, error) {
	if len(source) < 248 {
		return nil, errors.New("红果 V5 載體至少需要 248 位元組")
	}
	wire := [8]int{6, 5, 3, 4, 2, 7, 1, 0}
	compact := [8]int{1, 7, 3, 6, 2, 0, 4, 5}
	var plaintext [32]byte
	for i := 0; i < 31; i++ {
		for j := 0; j < 8; j++ {
			plaintext[i] |= byte((uint32(source[i*8+j]) >> wire[j]) & 1 << compact[j])
		}
	}
	plaintext[31] = 1
	first := c.block(hongguoV5Xor(plaintext[:16], iv))
	second := c.block(hongguoV5Xor(plaintext[16:], first[:]))
	var key [32]byte
	copy(key[:16], first)
	copy(key[16:], second)
	output := append([]byte(nil), source...)
	for i := 0; i < 31; i++ {
		for j := 0; j < 8; j++ {
			at := i*8 + j
			output[at] = (output[at] & ^(byte(1) << wire[j])) | byte((uint32(key[i])>>compact[j])&1)<<wire[j]
		}
	}
	return append(key[31:], output...), nil
}

func hongguoV5XmXor(data, key []byte) []byte {
	encoded := make([]byte, len(data))
	rotate4 := func(v byte) byte { return (v << 4) | (v >> 4) }
	rotate3 := func(v byte) byte { return (v << 3) | (v >> 5) }
	for i := 0; i < len(data); i++ {
		at := (i * 4) & 28
		d0, d1 := key[at], key[at+1]
		value := ^(rotate4(data[i]) + d0) ^ d1
		value = rotate3(value)
		encoded[len(data)-i-1] = ^((value + d1) & 255) ^ d0
	}
	last := encoded[len(encoded)-1] ^ encoded[len(encoded)-2]
	first := encoded[0]
	encoded[0] = (^last + first)
	encoded[1] = (encoded[0] ^ encoded[len(encoded)-1] ^ 254) + encoded[1]
	encoded[2] = encoded[2] + ((last - first) ^ rotate3(encoded[1]) ^ 2)
	for i := 0; i < len(encoded)-4; i++ {
		temp := rotate3(encoded[i+2]) ^ encoded[i+1] ^ byte(i+3)
		encoded[i+3] = (^temp + encoded[i+3])
	}
	encoded[len(encoded)-1] ^= encoded[len(encoded)-2]
	var sum uint32
	for i := 1; i < len(encoded); i++ {
		sum += uint32(encoded[i])
	}
	encoded[0] = (encoded[0] ^ encoded[1]) + byte(sum)
	return encoded
}

func hongguoV5Medusa(query, f13 []byte, ts uint32, who hongguoV5Identity, field21 uint16) (string, error) {
	var processNonce [18]byte
	if _, err := rand.Read(processNonce[:]); err != nil {
		return "", err
	}
	var started [4]byte
	binary.LittleEndian.PutUint32(started[:], uint32(time.Now().UnixMilli()))
	var device hongguoV5Proto
	deviceToken := base64.RawURLEncoding.EncodeToString(processNonce[:])
	if len(deviceToken) != 25 || deviceToken[0] != 'A' {
		deviceToken = "A" + (deviceToken + strings.Repeat("A", 24))[:24]
	}
	startedMs := time.Now().UnixMilli()
	device.sint(1, 1)
	device.sint(2, 2)
	device.bytesField(3, []byte(hongguoV5Aid))
	device.bytesField(4, []byte(who.DeviceID))
	device.bytesField(5, []byte(deviceToken))
	device.bytesField(6, []byte(hongguoV5NoPerm))
	device.sint(7, -888888)
	device.sint(8, -888888)
	device.sint(9, 3)
	device.sint(10, -888888)
	device.bytesField(11, []byte("!notset!"))
	device.bytesField(12, []byte("Asia/Shanghai,8"))
	device.bytesField(13, []byte("zh_CN"))
	device.sint(14, 4)
	device.floatField(16, 0)
	device.floatField(17, 0)
	device.floatField(18, 0)
	device.floatField(19, 0)
	device.floatField(20, 0)
	device.floatField(21, 0)
	device.bytesField(22, []byte(hongguoV5OsVersion))
	device.sint(23, 41)
	device.sint(24, 36)
	device.sint(25, startedMs)
	device.sint(26, startedMs)
	device.sint(27, startedMs)
	device.sint(28, startedMs)
	device.sint(29, -1)
	device.bytesField(30, []byte(hongguoV5DeviceType))
	device.bytesField(31, []byte(hongguoV5Brand))
	device.bytesField(32, []byte(hongguoV5DeviceType))
	device.bytesField(33, []byte(hongguoV5DeviceType))
	device.bytesField(34, []byte(hongguoV5Brand))
	device.bytesField(35, []byte(hongguoV5Brand))
	device.bytesField(36, []byte(hongguoV5Brand))
	device.sint(38, 31)
	deviceBytes := device.buf
	var env hongguoV5Proto
	env.sint(1, int64(100+mathrand.Intn(21)))
	env.sint(2, 247235599)
	env.sint(3, 247235596)
	env.sint(5, 7)
	env.bytesField(6, []byte(hongguoV5EnvVersion))
	env.sint(7, int64(10001+mathrand.Intn(2000)))
	env.bytesField(8, []byte(hongguoV5Channel))
	var proto13 hongguoV5Proto
	proto13.sint(1, int64(ts))
	proto13.sint(2, -2)
	proto13.sint(4, 200)
	env.nested(13, proto13.buf)
	env.nested(12, deviceBytes)
	env.bytesField(14, []byte(who.VersionName))
	flagsRaw, err := hexDecode("4480000000000000")
	if err != nil {
		return "", err
	}
	var flags [8]byte
	copy(flags[:], flagsRaw)
	var nonceBuf [4]byte
	binary.LittleEndian.PutUint32(nonceBuf[:], hongguoV5Random32())
	nonce := binary.LittleEndian.Uint32(nonceBuf[:])
	high := (nonce >> 16) & 255
	signKey, err := hexDecode(hongguoV5SignKeyHex)
	if err != nil {
		return "", err
	}
	magic, err := hexDecode(hongguoV5MagicHex)
	if err != nil {
		return "", err
	}
	var message hongguoV5Proto
	message.bytesField(1, magic)
	message.sint(2, 5)
	message.sint(3, int64(nonce))
	message.bytesField(4, []byte(hongguoV5Aid))
	message.bytesField(5, []byte(who.DeviceID))
	message.bytesField(6, []byte("646637794"))
	message.bytesField(7, []byte(who.VersionName))
	message.bytesField(8, []byte(hongguoV5MlVersion))
	message.sint(9, 0x040a0300)
	message.bytesField(10, flags[:])
	message.sint(12, int64(ts))
	message.bytesField(13, f13)
	message.bytesField(14, query[:6])
	var nested hongguoV5Proto
	nested.sint(1, 305)
	nested.sint(2, 4)
	nested.sint(3, 694367)
	nested.sint(5, 1621072674)
	message.nested(15, nested.buf)
	message.bytesField(16, []byte(deviceToken))
	message.sint(17, int64(ts))
	message.bytesField(20, []byte("none"))
	message.sint(21, int64(field21))
	message.nested(23, env.buf)
	message.bytesField(24, []byte(hongguoV5JsonExtra))
	hash := hongguoSM3(append(append(append([]byte(nil), signKey...), hongguoV5Le32(nonce)...), signKey...))
	seed := hongguoV5Le32(^(((high << 11) | (nonce >> 24)) ^ (high >> 5) ^ high))
	transformed := hongguoV5XmXor(message.buf, hash[:])
	transformed = append(flags[:], transformed...)
	for i := len(transformed) - 1; i >= 0; i-- {
		transformed[i] ^= seed[(3-i%4)&3]
	}
	check := uint32(0x18000001) | uint32(query[0]&63)<<14 | uint32(f13[0]&63)<<8
	var packed [4]byte
	binary.LittleEndian.PutUint32(packed[:], hongguoV5Random32())
	full := append([]byte{0xca}, packed[:]...)
	full = append(full, hongguoV5Le32(check)...)
	full = append(full, transformed...)
	full = append(full, byte(nonce>>16), byte(nonce>>24))
	carrierKeyLow := md5.Sum(signKey[:16])
	carrierKeyHigh := md5.Sum(signKey[16:])
	carrier := newHongguoV5Carrier(carrierKeyLow[:], ts)
	encrypted, err := carrier.encrypt(full, carrierKeyHigh[:])
	if err != nil {
		return "", err
	}
	prefix := append(hongguoV5Le32(5), magic...)
	timeWords := hongguoV5Le32(ts)
	for i := range prefix {
		prefix[i] ^= timeWords[i&3]
	}
	head := []byte{byte(nonce), byte(nonce >> 8), 0, 1}
	return base64.StdEncoding.EncodeToString(append(append(prefix, head...), encrypted...)), nil
}

func hongguoV5Helios(ts uint32) (string, error) {
	var nonceBuf [4]byte
	binary.LittleEndian.PutUint32(nonceBuf[:], hongguoV5Random32())
	digest := md5.Sum(append(nonceBuf[:], []byte(hongguoV5Aid)...))
	ascii := []byte(fmt.Sprintf("%x", digest))
	var words [4]uint64
	words[0] = binary.LittleEndian.Uint64(ascii[0:8])
	words[1] = binary.LittleEndian.Uint64(ascii[8:16])
	words[2] = binary.LittleEndian.Uint64(ascii[16:24])
	words[3] = binary.LittleEndian.Uint64(ascii[24:32])
	table := []uint64{words[0]}
	b0, b8 := words[1], words[2]
	queue := []uint64{words[0], words[1], words[2], words[3]}
	for i := 0; i < 34; i++ {
		value := bits.RotateLeft64(b8, -8) + b0
		value ^= uint64(i)
		table = append(table, value)
		value ^= bits.RotateLeft64(b0, 61)
		table = append(table, value)
		b0 = value
		b8 = queue[0]
		queue = queue[1:]
		queue = append(queue, value)
	}
	text := []byte(fmt.Sprintf("%d-646637794-8662", ts))
	padding := 16 - len(text)%16
	data := append(append([]byte(nil), text...), bytes.Repeat([]byte{byte(padding)}, padding)...)
	out := make([]byte, len(data))
	for at := 0; at < len(data); at += 16 {
		a, b := binary.LittleEndian.Uint64(data[at:]), binary.LittleEndian.Uint64(data[at+8:])
		for i := 0; i < 34; i++ {
			b = table[i] ^ (a + bits.RotateLeft64(b, -8))
			a = b ^ bits.RotateLeft64(a, 61)
		}
		binary.LittleEndian.PutUint64(out[at:], a)
		binary.LittleEndian.PutUint64(out[at+8:], b)
	}
	return base64.StdEncoding.EncodeToString(append(nonceBuf[:], out...)), nil
}

func hongguoV5Encode(value string) string {
	var out strings.Builder
	for i := 0; i < len(value); i++ {
		c := value[i]
		if (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~' || c == '*' {
			out.WriteByte(c)
		} else {
			fmt.Fprintf(&out, "%%%02X", c)
		}
	}
	return out.String()
}

func hongguoV5Random32() uint32 {
	var buf [4]byte
	if _, err := rand.Read(buf[:]); err != nil {
		return uint32(time.Now().UnixNano())
	}
	return binary.LittleEndian.Uint32(buf[:])
}

type hongguoV5Request struct {
	URL     string
	Headers map[string]string
}

func signHongguoPlaybackV5(base string, values url.Values, body []byte, now time.Time, field21 uint16) (hongguoV5Request, error) {
	parsed, err := url.Parse(base)
	if err != nil || parsed.Scheme != "https" {
		return hongguoV5Request{}, fmt.Errorf("红果 V5 base URL 無效")
	}
	ts := uint32(now.Unix())
	var bodyHash [16]byte
	if body != nil {
		bodyHash = md5.Sum(body)
	} else {
		bodyHash = md5.Sum(nil)
	}
	query := url.Values{}
	for key, list := range values {
		if len(list) > 0 {
			query[key] = []string{list[0]}
		}
	}
	ordered := make([]string, 0, len(query)+1)
	for _, key := range []string{"aid", "app_name", "version_code", "version_name", "update_version_code", "manifest_version_code", "os", "ssmix", "channel", "device_platform", "device_type", "device_brand", "os_version", "os_api", "ac", "language", "host_abi", "iid", "cdid", "device_id"} {
		if list := query[key]; len(list) > 0 {
			ordered = append(ordered, hongguoV5Encode(key)+"="+hongguoV5Encode(list[0]))
		}
	}
	var branch uint32 = 0xFF
	var queryString string
	var queryHashBytes [32]byte
	for offset := 0; offset <= 1023; offset++ {
		ticket := strconv.FormatInt(now.UnixMilli()+int64(offset), 10)
		queryString = strings.Join(append(ordered, "_rticket="+hongguoV5Encode(ticket)), "&")
		queryHash := hongguoSM3([]byte(queryString))
		queryHashBytes = queryHash
		branch = hongguoV5Branch(queryHashBytes[:], bodyHash[:], ts)
		if branch == 12 {
			break
		}
	}
	if branch != 12 {
		return hongguoV5Request{}, fmt.Errorf("红果 V5 分支選擇失敗 branch=%d ts=%d qs=%s", branch, ts, queryString)
	}
	f13, err := hongguoV5HashF13(queryHashBytes[:], bodyHash[:], ts)
	if err != nil {
		return hongguoV5Request{}, err
	}
	who := hongguoV5Identity{DeviceID: query.Get("device_id"), InstallID: query.Get("iid"), VersionName: query.Get("version_name"), VersionCode: query.Get("version_code")}
	medusaHeader, err := hongguoV5Medusa(queryHashBytes[:], f13, ts, who, field21)
	if err != nil {
		return hongguoV5Request{}, err
	}
	heliosHeader, err := hongguoV5Helios(ts)
	if err != nil {
		return hongguoV5Request{}, err
	}
	headers := map[string]string{
		"x-khronos": strconv.FormatUint(uint64(ts), 10),
		"x-helios":  heliosHeader,
		"x-medusa":  medusaHeader,
	}
	if body != nil {
		headers["x-ss-stub"] = strings.ToUpper(fmt.Sprintf("%x", bodyHash))
	}
	return hongguoV5Request{URL: parsed.Scheme + "://" + parsed.Host + parsed.Path + "?" + queryString, Headers: headers}, nil
}

type hongguoV5Route struct {
	base           string
	path           string
	method         string
	versionCode    string
	versionName    string
	payload        map[string]any
	query          url.Values
	gzipBody       bool
	userAgent      string
	queryOverrides map[string]string
	noSign         bool
	argusSign      bool
	tabPairs       [][2]string
}

func (d *Downloader) resolveHongguoV5Playback(ctx context.Context, seriesID, videoID string) (providerMedia, error) {
	client := d.hongguoClient()
	client.mu.Lock()
	deviceID, installID := client.state.DeviceID, client.state.InstallID
	client.mu.Unlock()
	if deviceID == "" || deviceID == "0" || installID == "" || installID == "0" {
		if reg, err := d.registerHongguoDevice(ctx); err == nil && reg != nil {
			if reg.DeviceID != "" {
				deviceID = reg.DeviceID
				client.mu.Lock()
				client.state.DeviceID = reg.DeviceID
				client.mu.Unlock()
			}
			if reg.InstallID != "" {
				installID = reg.InstallID
				client.mu.Lock()
				client.state.InstallID = reg.InstallID
				client.mu.Unlock()
			}
		}
	}
	client.mu.Lock()
	inCooldown := time.Now().Before(client.state.V5CooldownUntil)
	client.mu.Unlock()
	if inCooldown {
		return providerMedia{}, errors.New("红果 V5 冷卻中，改走備援取流")
	}
	cdid := newHongguoDeviceID()
	modelPayload := hongguoAppModelPayload(videoID, "1004")
	preloadPayload := hongguoAppPreloadPayload(videoID)
	legacyPayload := map[string]any{"video_id": videoID, "content_type": 1004, "biz_param": map[string]any{"device_level": 3, "video_platform": 3}}
	webModelPayload := map[string]any{
		"video_id": videoID, "video_id_type": 0, "device_level": 1,
		"need_all_video_definition": true, "need_mp4_align": false,
		"use_os_player": false, "video_platform": 1024, "source": 0, "from_video_id": "",
	}
	routes := []hongguoV5Route{
		// kuoluoss/zhenguojian 0.7.19 實測：video_tab GET + 真實 551 Argus/Ladon 簽章；
		// 時間戳佔位簽章會被上游回 HTTP 200 空 body；UA 版本號必須與 query 一致。
		{base: "https://api5-normal-sinfonlineb.fqnovel.com", path: "/reading/bookapi/video_tab/multi_video_model/v1/", method: http.MethodGet, versionCode: "73932", versionName: "7.3.9.32", argusSign: true, tabPairs: hongguoVideoTabPairs(videoID), queryOverrides: map[string]string{"version_name": "7.3.9.32", "resolution": "1280*2772", "dpi": "520", "pv_player": "73932", "compliance_status": "0", "need_personal_recommend": "1", "player_so_load": "1", "is_android_pad_screen": "0", "dragon_device_type": "phone"}},
		// miaoxiaohu/hongguoTV 2026-10-28 實測：站方播放取址改驗「註冊身份 + 無簽名」，
		// 帶 V5 簽名頭反而 200 空 body；此路不帶簽名頭直接取址，device_level=3 回全集 1080p。
		{base: "https://api5-normal-sinfonlineb.fqnovel.com", path: "/novel/player/multi_video_model/v1/", method: http.MethodPost, versionCode: "71332", versionName: "7.1.3.32", payload: hongguoNoSignModelPayload(videoID), userAgent: "com.phoenix.read/71532 (Linux; U; Android 9; SM-N9860; Build/PQ3A.190705.10241111;tt-ok/3.12.13.20)", noSign: true},
		// skydeadpeng/hongguo-android-cast 實測配方：/novel/player/multi_video_model/player/v1
		// 三標頭 V5 簽章 + gzip 正文 + device_level=1（談成 bytevc1 可播檔），
		// level 3/4 只回 bytevc2-only 模型，0.6.88 起由 decryption_key 解密保留高畫質。
		{base: "https://api5-normal-sinfonlinea.fqnovel.com", path: "/novel/player/multi_video_model/player/v1", method: http.MethodPost, versionCode: "74332", versionName: "7.4.3.32", payload: hongguoPlayerV1Payload(videoID), gzipBody: true, userAgent: "com.phoenix.read/73932 (Linux; U; Android 12; zh_CN_#Hans; PGT-AN10; Build/V417IR;tt-ok/3.12.13.20)", queryOverrides: map[string]string{"app_name": "novelread", "channel": "vivo_8662_64", "device_type": "PGT-AN10", "os_version": "12"}},
		{base: "https://reading.snssdk.com", path: "/novel/player/video_model/v1/", method: http.MethodPost, versionCode: "74732", versionName: "7.4.7.32", payload: webModelPayload, gzipBody: true, userAgent: "okhttp/4.12.0"},
		{base: "https://api5-normal-sinfonlinea.fqnovel.com", path: "/novel/player/multi_video_model/v1/", method: http.MethodPost, versionCode: "74532", versionName: "7.4.5.32", payload: modelPayload},
		{base: "https://api5-normal-sinfonlineb.fqnovel.com", path: "/novel/player/multi_video_model/v1/", method: http.MethodPost, versionCode: "74532", versionName: "7.4.5.32", payload: modelPayload},
		{base: "https://api5-normal-sinfonlinec.fqnovel.com", path: "/novel/player/multi_video_model/v1/", method: http.MethodPost, versionCode: "74532", versionName: "7.4.5.32", payload: modelPayload},

		{base: "https://reading.snssdk.com", path: "/novel/player/video_model/v1/", method: http.MethodPost, versionCode: "74732", versionName: "7.4.7.32", payload: legacyPayload, gzipBody: true, userAgent: "okhttp/4.12.0"},
		{base: "https://reading.snssdk.com", path: "/novel/player/multi_video_model/preload/v1", method: http.MethodPost, versionCode: "74532", versionName: "7.4.5.32", payload: preloadPayload},
	}
	var lastErr error
	emptyStreak := 0
	emptyHits := 0
	for attempt := 0; attempt < 3; attempt++ {
		if attempt > 0 {
			// kuoluoss/zhenguojian 0.7.19：重用身份會被上游判重回空 body，每次重試換全新匿名身份。
			client.mu.Lock()
			client.state.DeviceID, client.state.InstallID = "", ""
			client.mu.Unlock()
			if reg, regErr := d.registerHongguoDevice(ctx); regErr == nil && reg != nil {
				if reg.DeviceID != "" {
					deviceID = reg.DeviceID
				}
				if reg.InstallID != "" {
					installID = reg.InstallID
				}
				client.mu.Lock()
				client.state.DeviceID = deviceID
				client.state.InstallID = installID
				client.mu.Unlock()
			}
			cdid = newHongguoDeviceID()
		}
		for _, route := range routes {
			values := url.Values{
				"aid": {"8662"}, "app_name": {hongguoV5AppName},
				"os": {"android"}, "ssmix": {"a"}, "channel": {hongguoV5Channel},
				"device_platform": {"android"}, "device_type": {hongguoV5DeviceType},
				"device_brand": {"Redmi"}, "os_version": {hongguoV5OsVersion},
				"os_api": {"36"}, "ac": {"wifi"}, "language": {"zh"},
				"host_abi": {"arm64-v8a"}, "device_id": {deviceID}, "iid": {installID}, "cdid": {cdid},
			}
			if route.versionCode != "" {
				values.Set("version_code", route.versionCode)
				values.Set("update_version_code", route.versionCode)
				values.Set("manifest_version_code", route.versionCode)
			}
			for key, value := range route.queryOverrides {
				values.Set(key, value)
			}
			var body []byte
			if route.payload != nil && route.method == http.MethodPost {
				rawJSON, marshalErr := json.Marshal(route.payload)
				if marshalErr != nil {
					lastErr = marshalErr
					continue
				}
				if route.gzipBody {
					var gz bytes.Buffer
					gzw, gzErr := gzip.NewWriterLevel(&gz, gzip.BestCompression)
					if gzErr != nil {
						lastErr = gzErr
						continue
					}
					if _, gzErr = gzw.Write(rawJSON); gzErr != nil {
						lastErr = gzErr
						continue
					}
					if gzErr = gzw.Close(); gzErr != nil {
						lastErr = gzErr
						continue
					}
					body = gz.Bytes()
				} else {
					body = rawJSON
				}
			}
			var signed hongguoV5Request
			var lastSignErr error
			if route.argusSign {
				argusQuery, ts := hongguoArgusQueryParts(route, values, deviceID, installID, cdid)
				signed.URL = route.base + route.path + "?" + argusQuery
				argusHeaders, argusErr := hongguoArgusPlaybackHeaders(argusQuery, body, ts)
				if argusErr != nil {
					lastErr = argusErr
					continue
				}
				if signed.Headers == nil {
					signed.Headers = map[string]string{}
				}
				for key, value := range argusHeaders {
					signed.Headers[key] = value
				}
			} else if route.noSign {
				signed.URL = route.base + route.path + "?" + values.Encode() + "&_rticket=" + strconv.FormatUint(uint64(hongguoV5Random32()), 10)
			} else {
				for attempt := 0; attempt < 24; attempt++ {
					stamp := time.Now().Add(time.Duration(attempt) * time.Second).Add(time.Duration(attempt*137) * time.Millisecond)
					signed, lastSignErr = signHongguoPlaybackV5(route.base+route.path, values, body, stamp, hongguoV5Field21)
					if lastSignErr == nil {
						break
					}
					lastErr = lastSignErr
				}
			}
			if lastSignErr != nil {
				continue
			}
			if route.query != nil {
				signed.URL = signed.URL + "&" + route.query.Encode()
			}
			request, err := http.NewRequestWithContext(ctx, route.method, signed.URL, bytes.NewReader(body))
			if err != nil {
				lastErr = err
				continue
			}
			if route.method == http.MethodPost {
				request.Header.Set("Content-Type", "application/json; charset=utf-8")
				request.Header.Set("Accept", "application/json")
				if route.gzipBody {
					request.Header.Set("Content-Encoding", "gzip")
				}
			}
			if route.userAgent != "" {
				request.Header.Set("User-Agent", route.userAgent)
			} else {
				request.Header.Set("User-Agent", hongguoV5PlayerUA)
			}
			if route.argusSign {
				request.Header.Set("Accept", "application/json; charset=utf-8,application/x-protobuf")
				request.Header.Set("sdk-version", "2")
				request.Header.Set("x-xs-from-web", "0")
				request.Header.Set("passport-sdk-version", "50561")
				request.Header.Set("x-ss-dp", "8662")
				request.Header.Set("x-tt-request-tag", "t=0;n=0")
				request.Header.Set("x-tt-dt", "")
				request.Header.Set("x-tt-store-region", "cn")
				request.Header.Set("x-tt-store-region-src", "did")
				request.Header.Set("User-Agent", strings.Replace(hongguoV5PlayerUA, "71532", route.versionCode, 1))
			}
			for key, value := range signed.Headers {
				request.Header.Set(key, value)
			}
			routeStart := time.Now()
			response, err := d.doPreparedCatalogRequest(request, 20*time.Second, func(*http.Request) {})
			if err != nil {
				fmt.Printf("[hongguoV5] route=%s err=%v elapsed=%s\n", route.path, err, time.Since(routeStart))
				lastErr = err
				continue
			}
			content, readErr := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
			response.Body.Close()
			if readErr != nil {
				lastErr = readErr
				continue
			}
			fmt.Printf("[hongguoV5] route=%s status=%d elapsed=%s\n", route.path, response.StatusCode, time.Since(routeStart))
			if response.StatusCode != http.StatusOK {
				lastErr = fmt.Errorf("红果 V5 接口 HTTP %d", response.StatusCode)
				if route.method == http.MethodPost {
					if fallbackMedia, fallbackErr := d.retryHongguoV5RouteAsGet(ctx, signed, videoID); fallbackErr == nil {
						return fallbackMedia, nil
					}
				}
				continue
			}
			fmt.Printf("[hongguoV5] route=%s contentLen=%d\n", route.path, len(content))
			if len(content) == 0 {
				lastErr = errors.New("红果 V5 接口未返回有效資料")
				emptyStreak++
				emptyHits++
				if emptyStreak >= 3 {
					cdid = newHongguoDeviceID()
					if reg, regErr := d.registerHongguoDevice(ctx); regErr == nil && reg != nil && reg.DeviceID != "" {
						deviceID, installID = reg.DeviceID, reg.InstallID
						client.mu.Lock()
						client.state.DeviceID = reg.DeviceID
						client.state.InstallID = reg.InstallID
						client.mu.Unlock()
					}
					emptyStreak = 0
					break
				}
				continue
			}
			emptyStreak = 0
			var result map[string]any
			decoder := json.NewDecoder(bytes.NewReader(content))
			decoder.UseNumber()
			if err := decoder.Decode(&result); err != nil || result == nil {
				lastErr = errors.New("红果 V5 接口返回格式異常")
				continue
			}
			model, ok := findHongguoVideoModel(result, videoID)
			if !ok {
				lastErr = errors.New("红果 V5 接口未返回播放資訊")
				continue
			}
			if modelDump, dumpErr := json.Marshal(model); dumpErr == nil {
				fmt.Printf("[hongguoV5] route=%s model=%s\n", route.path, truncate(string(modelDump), 6000))
			}
			media, err := selectHongguoAppMedia(model)
			if err == nil {
				fmt.Printf("[hongguoV5] route=%s select ok quality=%d\n", route.path, media.Quality)
				return media, nil
			}
			fmt.Printf("[hongguoV5] route=%s select err=%v\n", route.path, err)
			if route.argusSign {
				// kuoluoss/zhenguojian：短時間重用身份會被上游判重回傳無 video_list 的模型；
				// select 失敗時立即換全新匿名身份重試同一條 argus 路由。
				if retryMedia, retryErr := d.retryHongguoArgusRoute(ctx, route, values, body, videoID); retryErr == nil {
					fmt.Printf("[hongguoV5] route=%s argus retry ok quality=%d\n", route.path, retryMedia.Quality)
					return retryMedia, nil
				} else {
					fmt.Printf("[hongguoV5] route=%s argus retry err=%v\n", route.path, retryErr)
				}
			}
			// 模型無可用 video_list 時改走官方 fallback_api（vas-lf-x.snssdk.com fplay）。
			fallbackModel := model
			if strings.TrimSpace(mapString(fallbackModel, "fallback_api")) == "" && strings.TrimSpace(mapString(nestedMap(fallbackModel, "fallback_api"), "fallback_api", "url", "play_url")) == "" {
				if address := findHongguoFallbackAddress(result); address != "" {
					fallbackModel = map[string]any{"fallback_api": address}
				}
			}
			if fallbackMedia, fbErr := d.resolveHongguoFallbackMedia(ctx, fallbackModel); fbErr == nil {
				fmt.Printf("[hongguoV5] route=%s fallback_api ok quality=%d\n", route.path, fallbackMedia.Quality)
				return fallbackMedia, nil
			} else {
				fmt.Printf("[hongguoV5] route=%s fallback_api err=%v\n", route.path, fbErr)
			}
			lastErr = err
		}
	}
	if emptyHits >= 3 {
		client.mu.Lock()
		client.state.V5CooldownUntil = time.Now().Add(60 * time.Second)
		client.mu.Unlock()
	}
	return providerMedia{}, lastErr
}

type hongguoDeviceReg struct {
	DeviceID  string
	InstallID string
}

var hongguoRegisterKdfSaltHex = "4dd4c2e6b83162090e52b3c7a6733ba41cb2462b829ab58a196b39db57177524f49baf7f08e8d68d26a72e37c1a95a2f1f05a51892aef2949732b62a38aadd58"

// hongguoTTEncrypt 對齊 wayhomeGG/hongguo-downloader：MAGIC(6B) + 隨機32B +
// AES-128-CBC(key/iv 來自 SHA512(SHA512(rnd)+KDF_SALT)) 加密 SHA512(data)+data。
func hongguoTTEncrypt(data []byte) ([]byte, error) {
	salt, err := hex.DecodeString(hongguoRegisterKdfSaltHex)
	if err != nil {
		return nil, err
	}
	rnd := make([]byte, 32)
	if _, err := rand.Read(rnd); err != nil {
		return nil, err
	}
	inner := sha512.Sum512(rnd)
	derived := sha512.Sum512(append(inner[:], salt...))
	dataDigest := sha512.Sum512(data)
	plain := append(dataDigest[:], data...)
	pad := 16 - len(plain)%16
	plain = append(plain, bytes.Repeat([]byte{byte(pad)}, pad)...)
	block, err := aes.NewCipher(derived[:16])
	if err != nil {
		return nil, err
	}
	ciphertext := make([]byte, len(plain))
	cipher.NewCBCEncrypter(block, derived[16:32]).CryptBlocks(ciphertext, plain)
	magic, err := hex.DecodeString("746305100000")
	if err != nil {
		return nil, err
	}
	return append(append(magic, rnd...), ciphertext...), nil
}

func hongguoRandomHex(n int) string {
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		return ""
	}
	return hex.EncodeToString(buf)
}

// registerHongguoDevice 對齊 wayhomeGG/hongguo-downloader（2026-12-21 修復版）：
// log5-applog-lf.fqnovel.com 加密註冊接口會回傳真實 device_id / install_id，
// 舊 log.snssdk.com 明文註冊固定回 0 導致播放模型空回應。
func (d *Downloader) registerHongguoDevice(ctx context.Context) (*hongguoDeviceReg, error) {
	cdid := newHongguoDeviceID()
	nowMS := time.Now().UnixMilli()
	header := map[string]any{
		"display_name":          "红果免费短剧",
		"update_version_code":   73932,
		"manifest_version_code": 73932,
		"app_version_minor":     "7.3.9.32",
		"aid":                   8662,
		"channel":               "update_64",
		"package":               "com.phoenix.read",
		"app_version":           "7.3.9.32",
		"version_code":          73932,
		"sdk_version":           "3.7.0-rc.34-fanqie-xiaoshuo",
		"sdk_target_version":    29,
		"git_hash":              "3a88f4e",
		"os":                    "Android",
		"os_version":            "16",
		"os_api":                36,
		"device_model":          hongguoV5DeviceType,
		"device_brand":          "Redmi",
		"cpu_abi":               "arm64-v8a",
		"release_build":         "b5e187f",
		"density_dpi":           520,
		"display_density":       "mdpi",
		"resolution":            "1280x2772",
		"language":              "zh",
		"timezone":              8,
		"access":                "wifi",
		"not_request_sender":    0,
		"carrier":               "CHINA MOBILE",
		"mcc_mnc":               "46000",
		"rom":                   "eng.root.20231116.160340",
		"rom_version":           "W528JS release-keys",
		"cdid":                  cdid,
		"sig_hash":              "56a962410c494bbaf0b58dba20cae56f",
		"openudid":              hongguoRandomHex(8),
		"clientudid":            newHongguoDeviceID(),
		"ipv6_list":             []string{},
		"region":                "CN",
		"tz_name":               "Asia/Shanghai",
		"tz_offset":             28800,
		"sim_region":            "cn",
		"sim_serial_number":     []string{},
		"oaid_may_support":      false,
		"req_id":                newHongguoDeviceID(),
		"device_platform":       "android",
		"custom": map[string]any{
			"account_region_src": "fallback", "account_region": "cn",
			"host_bit": 64, "dragon_device_type": "phone",
		},
		"pre_installed_channel":  "",
		"apk_first_install_time": nowMS,
		"is_system_app":          0,
		"sdk_flavor":             "china",
		"guest_mode":             0,
	}
	raw, err := json.Marshal(map[string]any{"magic_tag": "ss_app_log", "header": header, "_gen_time": nowMS})
	if err != nil {
		return nil, err
	}
	var gz bytes.Buffer
	gzw, err := gzip.NewWriterLevel(&gz, gzip.BestCompression)
	if err != nil {
		return nil, err
	}
	if _, err := gzw.Write(raw); err != nil {
		return nil, err
	}
	if err := gzw.Close(); err != nil {
		return nil, err
	}
	encrypted, err := hongguoTTEncrypt(gz.Bytes())
	if err != nil {
		return nil, err
	}
	ts := strconv.FormatInt(nowMS, 10)
	u := "https://log5-applog-lf.fqnovel.com/service/2/device_register/?tt_data=a&cronet_version=8d40f833_2026-03-03&ttnet_version=4.2.243.31-douyin&use_store_region_cookie=1&req_id=" + ts
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, u, bytes.NewReader(encrypted))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/octet-stream;tt-data=a")
	req.Header.Set("User-Agent", hongguoV5PlayerUA)
	req.Header.Set("Accept", "application/json")
	req.Header.Set("log-encode-type", "gzip")
	req.Header.Set("x-ss-dp", "8662")
	req.Header.Set("x-ss-req-ticket", ts)
	req.Header.Set("x-vc-bdturing-sdk-version", "4.0.3.cn")
	req.Header.Set("lc", "101")
	req.Header.Set("sdk-version", "2")
	req.Header.Set("passport-sdk-version", "5051452")
	req.Header.Set("x-neptune", "-8|50:51:59:30:40:47:49:39")
	req.Header.Set("x-ss-stub", strings.ToUpper(fmt.Sprintf("%x", md5.Sum(encrypted))))
	cli := &http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: false}}
	defer cli.CloseIdleConnections()
	resp, err := cli.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("红果设备注册 HTTP %d", resp.StatusCode)
	}
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, err
	}
	var parsed struct {
		DeviceIDStr  json.RawMessage `json:"device_id_str"`
		DeviceID     json.RawMessage `json:"device_id"`
		InstallIDStr json.RawMessage `json:"install_id_str"`
		InstallID    json.RawMessage `json:"install_id"`
	}
	if err := json.Unmarshal(data, &parsed); err != nil {
		return nil, err
	}
	deviceID := hongguoPickNumericID(parsed.DeviceIDStr, parsed.DeviceID)
	installID := hongguoPickNumericID(parsed.InstallIDStr, parsed.InstallID)
	if deviceID == "" || installID == "" {
		return nil, fmt.Errorf("红果设备注册未返回有效 device_id/install_id")
	}
	return &hongguoDeviceReg{DeviceID: deviceID, InstallID: installID}, nil
}

// hongguoPickNumericID 對齊 wayhomeGG pickNumericId：接受正整數字串或 JSON 數字，0 與空值視為無效。
func hongguoPickNumericID(preferred, fallback json.RawMessage) string {
	for _, raw := range []json.RawMessage{preferred, fallback} {
		trimmed := strings.TrimSpace(string(raw))
		if trimmed == "" || trimmed == "null" {
			continue
		}
		var number json.Number
		if err := json.Unmarshal(raw, &number); err == nil {
			if value := number.String(); value != "0" {
				return value
			}
			continue
		}
		var text string
		if err := json.Unmarshal(raw, &text); err == nil && hongguoNumericID.MatchString(text) && text != "0" {
			return text
		}
	}
	return ""
}

func firstNonEmptyString(v string) string {
	if v == "" || v == "0" {
		return ""
	}
	return v
}

// hongguoNoSignModelPayload 對齊 miaoxiaohu/hongguoTV：biz_param device_level=3、
// need_all_video_definition=true、video_platform=1024、mixed_video_id_map 1004 通道。
func hongguoNoSignModelPayload(videoID string) map[string]any {
	return map[string]any{
		"biz_param": map[string]any{
			"detail_page_version": 0, "device_level": 3, "disable_digg_stat": false,
			"need_all_video_definition": true, "need_mp4_align": false,
			"use_os_player": false, "use_server_dns": false, "video_platform": 1024,
		},
		"mixed_video_id_map": map[string]any{"1004": []string{videoID}},
	}
}

func hongguoPlayerV1Payload(videoID string) map[string]any {
	return map[string]any{
		"biz_param": map[string]any{
			"detail_page_version": 0, "device_level": 1, "disable_digg_stat": false,
			"disable_video_relate_book": false, "need_all_video_definition": true,
			"need_mp4_align": false, "use_os_player": false, "use_server_dns": false,
			"video_platform": 1024,
		},
		"mixed_video_id_map": map[string]any{"1004": []string{videoID}},
		"dr_scene":           "player",
	}
}

func hongguoV5Gzip(raw []byte) []byte {
	var out bytes.Buffer
	zw, _ := gzip.NewWriterLevel(&out, gzip.BestSpeed)
	zw.Write(raw)
	zw.Close()
	return out.Bytes()
}

func (d *Downloader) retryHongguoV5RouteAsGet(ctx context.Context, signed hongguoV5Request, videoID string) (providerMedia, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, signed.URL, nil)
	if err != nil {
		return providerMedia{}, err
	}
	request.Header.Set("User-Agent", hongguoV5PlayerUA)
	for key, value := range signed.Headers {
		if key == "x-ss-stub" {
			continue
		}
		request.Header.Set(key, value)
	}
	client := &http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: false}}
	response, err := client.Do(request)
	if err != nil {
		return providerMedia{}, err
	}
	defer response.Body.Close()
	content, err := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
	if err != nil {
		return providerMedia{}, err
	}
	if response.StatusCode != http.StatusOK || len(content) == 0 || len(content) > providerMaxBodyBytes {
		return providerMedia{}, fmt.Errorf("红果 V5 GET 備援 HTTP %d", response.StatusCode)
	}
	var result map[string]any
	decoder := json.NewDecoder(bytes.NewReader(content))
	decoder.UseNumber()
	if err := decoder.Decode(&result); err != nil || result == nil {
		return providerMedia{}, errors.New("红果 V5 GET 備援返回格式異常")
	}
	model, ok := findHongguoVideoModel(result, videoID)
	if !ok {
		return providerMedia{}, errors.New("红果 V5 GET 備援未返回播放資訊")
	}
	return selectHongguoAppMedia(model)
}

// hongguoArgusQueryParts 依 kuoluoss/zhenguojian 0.7.19 的欄位順序組出位元組級精確的
// Argus 簽章 query，回傳組好字串與對應的 ts 秒數。
func hongguoArgusQueryParts(route hongguoV5Route, values url.Values, deviceID, installID, cdid string) (string, int64) {
	ps := make([]string, 0, len(values)+len(route.tabPairs)+3)
	for _, key := range []string{"aid", "app_name", "version_code", "version_name", "manifest_version_code", "update_version_code", "channel", "device_platform", "os", "ssmix", "device_type", "device_brand", "language", "os_api", "os_version", "resolution", "dpi", "ac", "host_abi", "dragon_device_type", "pv_player", "compliance_status", "need_personal_recommend", "player_so_load", "is_android_pad_screen"} {
		if raw := values.Get(key); raw != "" {
			ps = append(ps, hongguoV5Encode(key)+"="+hongguoV5Encode(raw))
		}
	}
	ps = append(ps, hongguoV5Encode("device_id")+"="+hongguoV5Encode(deviceID), hongguoV5Encode("iid")+"="+hongguoV5Encode(installID))
	if cdid != "" {
		ps = append(ps, hongguoV5Encode("cdid")+"="+hongguoV5Encode(cdid))
	}
	for _, pair := range route.tabPairs {
		ps = append(ps, hongguoV5Encode(pair[0])+"="+hongguoV5Encode(pair[1]))
	}
	ts := time.Now().Unix()
	ps = append(ps, hongguoV5Encode("ts")+"="+strconv.FormatInt(ts, 10), hongguoV5Encode("_rticket")+"="+strconv.FormatInt(time.Now().UnixMilli(), 10))
	return strings.Join(ps, "&"), ts
}

// retryHongguoArgusRoute 用全新匿名身份重打一次 argus video_tab 路由；
// 上游對短時間重複身份會回 HTTP 200 但 video_list 為空，換身份可取回完整模型。
func (d *Downloader) retryHongguoArgusRoute(ctx context.Context, route hongguoV5Route, values url.Values, body []byte, videoID string) (providerMedia, error) {
	client := d.hongguoClient()
	deviceID, installID := "", ""
	if reg, regErr := d.registerHongguoDevice(ctx); regErr == nil && reg != nil {
		if reg.DeviceID != "" {
			deviceID = reg.DeviceID
		}
		if reg.InstallID != "" {
			installID = reg.InstallID
		}
		client.mu.Lock()
		client.state.DeviceID = deviceID
		client.state.InstallID = installID
		client.mu.Unlock()
	}
	cdid := newHongguoDeviceID()
	argusQuery, ts := hongguoArgusQueryParts(route, values, deviceID, installID, cdid)
	argusHeaders, hErr := hongguoArgusPlaybackHeaders(argusQuery, body, ts)
	if hErr != nil {
		return providerMedia{}, hErr
	}
	request, err := http.NewRequestWithContext(ctx, route.method, route.base+route.path+"?"+argusQuery, bytes.NewReader(body))
	if err != nil {
		return providerMedia{}, err
	}
	for key, value := range argusHeaders {
		request.Header.Set(key, value)
	}
	request.Header.Set("Accept", "application/json; charset=utf-8,application/x-protobuf")
	request.Header.Set("sdk-version", "2")
	request.Header.Set("x-xs-from-web", "0")
	request.Header.Set("passport-sdk-version", "50561")
	request.Header.Set("x-ss-dp", "8662")
	request.Header.Set("x-tt-request-tag", "t=0;n=0")
	request.Header.Set("x-tt-dt", "")
	request.Header.Set("x-tt-store-region", "cn")
	request.Header.Set("x-tt-store-region-src", "did")
	request.Header.Set("User-Agent", strings.Replace(hongguoV5PlayerUA, "71532", route.versionCode, 1))
	response, err := d.doPreparedCatalogRequest(request, 20*time.Second, func(*http.Request) {})
	if err != nil {
		return providerMedia{}, err
	}
	content, readErr := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
	response.Body.Close()
	if readErr != nil {
		return providerMedia{}, readErr
	}
	if response.StatusCode != http.StatusOK || len(content) == 0 {
		return providerMedia{}, fmt.Errorf("argus 重試 HTTP %d bytes=%d", response.StatusCode, len(content))
	}
	var result map[string]any
	decoder := json.NewDecoder(bytes.NewReader(content))
	decoder.UseNumber()
	if err := decoder.Decode(&result); err != nil {
		return providerMedia{}, err
	}
	model, ok := findHongguoVideoModel(result, videoID)
	if !ok {
		return providerMedia{}, errors.New("argus 重試未返回播放資訊")
	}
	return selectHongguoAppMedia(model)
}

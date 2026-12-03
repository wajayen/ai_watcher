package hongguosign

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
)

// MedusaDevice is the phone a request claims to come from. With it,
// x-medusa carries the environment in the shape the SDK reports on a real
// device (decoded from the 7.4.5.32 app on 2026-11-23) instead of the
// emulator's "!notset!" placeholders.
type MedusaDevice struct {
	AppVersion, Model, Brand, OSVersion string
	// InstallMillis is when the app was installed (environment device
	// fields 25 and 27).
	InstallMillis int64
}

const (
	noPerm    = "!noperm!"
	noPermInt = -888888
	// medusaInstallAnchor is 2026-11-23 13:33 UTC, the day of the capture;
	// install times are spread over the 20 days before it.
	medusaInstallAnchor = 1795440816000
)

func newMedusaDeviceToken() string {
	var nonce [18]byte
	if _, err := rand.Read(nonce[:]); err != nil {
		return ""
	}
	return "A" + base64.RawURLEncoding.EncodeToString(nonce[:])
}

var (
	medusaEmulatorFlags = []byte{0x08, 0, 0, 0, 0, 0, 0, 0}
	// medusaDeviceFlags is message field 10 on a real device. Its first two
	// bytes are also bytes 4 and 5 of x-gorgon.
	medusaDeviceFlags = []byte{0x44, 0x80, 0, 0, 0, 0, 0, 0}
)

// flags is message field 10.
func (env MedusaEnv) flags() []byte {
	if env.Device != nil {
		return medusaDeviceFlags
	}
	return medusaEmulatorFlags
}

// medusaDeviceOf reads the device a signed query describes. It returns nil
// for a query without a model, which keeps the emulator's layout.
func medusaDeviceOf(query, deviceID string) *MedusaDevice {
	model := queryValue(query, "device_type")
	if model == "" {
		return nil
	}
	h := sha256.Sum256([]byte("medusa-device\x00" + deviceID))
	pick := func(i int, n uint32) uint32 { return binary.LittleEndian.Uint32(h[i*4:]) % n }
	const day = 24 * 60 * 60 * 1000
	return &MedusaDevice{
		AppVersion:    queryValue(query, "version_name"),
		Model:         model,
		Brand:         queryValue(query, "device_brand"),
		OSVersion:     queryValue(query, "os_version"),
		InstallMillis: medusaInstallAnchor - day - int64(pick(4, 20*day)),
	}
}

// medusaV5DeviceBlock is environment field 12 in a real device's layout.
func medusaV5DeviceBlock(deviceID string, env MedusaEnv, nowMillis int64) []byte {
	d := env.Device
	str := func(tag uint32, s string) []byte {
		if s == "" {
			s = notSet
		}
		return protoString(tag, s)
	}
	return concat(
		protoSInt(1, 1),
		protoString(3, appID),
		protoString(4, deviceID),
		protoString(5, notSet),
		protoString(6, noPerm),
		protoSInt(7, noPermInt),
		protoSInt(8, noPermInt),
		protoSInt(9, 3),
		protoSInt(10, noPermInt),
		protoString(11, notSet),
		protoString(12, "Asia/Shanghai,8"),
		protoString(13, "zh_CN"),
		protoSInt(14, 4),
		protoFloat(16, 0),
		protoFloat(17, 0),
		protoFloat(18, 0),
		protoFloat(19, 0),
		protoFloat(20, 0),
		protoFloat(21, 0),
		str(22, d.OSVersion),
		protoSInt(23, 41),
		protoSInt(24, 36),
		protoSInt(25, d.InstallMillis),
		protoSInt(26, env.LaunchMillis+540),
		protoSInt(27, d.InstallMillis),
		protoSInt(28, nowMillis),
		protoSInt(29, -1),
		str(30, d.Model),
		str(31, d.Brand),
		protoString(32, notSet),
		protoString(33, notSet),
		str(34, d.Model),
		str(35, d.Brand),
		str(36, d.Model),
		protoSInt(38, 31),
		protoSInt(40, env.LaunchMillis),
	)
}

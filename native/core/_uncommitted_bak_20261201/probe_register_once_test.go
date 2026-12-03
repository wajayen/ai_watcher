package core

import (
	"fmt"
	"testing"
)

func TestProbeRegisterOnce(t *testing.T) {
	res := registerHongguoDeviceOnce()
	if res.Err != nil {
		fmt.Printf("REGISTER ERR: %v\n", res.Err)
		return
	}
	fmt.Printf("REGISTER OK device_id=%s install_id=%s cookie=%q\n", res.DeviceID, res.InstallID, res.Cookie)
}

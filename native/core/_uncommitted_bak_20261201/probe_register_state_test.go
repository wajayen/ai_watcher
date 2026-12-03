package core

import (
	"fmt"
	"testing"
)

func TestProbeRegisterState(t *testing.T) {
	res := registerHongguoDeviceOnce()
	fmt.Printf("REGISTER: device_id=%s install_id=%s err=%v\n",
		res.DeviceID, res.InstallID, res.Err)
	fmt.Printf("REGISTER-cookie: %s\n", truncateCookie(res.Cookie))

	client := newHongguoClientForProbe()
	client.ensureHongguoRegistered()
	fmt.Printf("STATE-DeviceID=%s\n", client.state.DeviceID)
	fmt.Printf("STATE-InstallID=%s\n", client.state.InstallID)
	fmt.Printf("REG-ERR=%v\n", client.regResult.Err)
}
func truncateCookie(c string) string {
	if len(c) > 60 { return c[:60] + "..." }
	return c
}
func newHongguoClientForProbe() *hongguoAppClient {
	return &hongguoAppClient{state: hongguoCatalogState{DeviceID: newHongguoDeviceID(), InstallID: newHongguoDeviceID()}}
}

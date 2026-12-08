package core

import (
	"golang.org/x/sys/windows"
	"unsafe"
)

var nativePowerStatus = windows.NewLazySystemDLL("kernel32.dll").NewProc("GetSystemPowerStatus")

func nativePlatformDownloadEnvironment(environment nativeDownloadEnvironment) nativeDownloadEnvironment {
	var status struct {
		AC      byte
		Battery byte
		Percent byte
		Flags   byte
		Life    uint32
		Full    uint32
	}
	result, _, _ := nativePowerStatus.Call(uintptr(unsafe.Pointer(&status)))
	if result != 0 && status.AC != 255 {
		environment.ChargingKnown = true
		environment.Charging = status.AC == 1
	}
	return environment
}

//go:build !windows

package core

func nativePlatformDownloadEnvironment(environment nativeDownloadEnvironment) nativeDownloadEnvironment {
	return environment
}

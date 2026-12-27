import sys
sys.stdout.reconfigure(encoding='utf-8')
def show(path, a, b):
    print(f'=== {path} [{a+1},{b+1}] ===')
    with open(path, encoding='utf-8') as f:
        for i, line in enumerate(f):
            if a <= i <= b:
                print(f'{i+1:4d} | {line}')
show('lib/lan_download_catalog.dart', 131, 165)
show('lib/core_bridge.dart', 1, 60)
show('native/core/app_runtime.go', 130, 180)
show('native/core/app_runtime.go', 360, 380)
show('native/core/native_protocol_actions_generated.go', 1, 80)
show('native/core/app_lan_http.go', 185, 215)
show('native/core/app_lan.go', 20, 45)
show('native/core/app_dispatch_media.go', 1, 60)

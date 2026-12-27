import sys
sys.stdout.reconfigure(encoding='utf-8')
def show(path, a, b):
    print(f'=== {path} [{a+1},{b+1}] ===')
    with open(path, encoding='utf-8') as f:
        for i, line in enumerate(f):
            if a <= i <= b:
                print(f'{i+1:4d} | {line}')
show('app_build.go', 1, 70)
show('app_dispatch.go', 1, 40)
show('app_cover_repair.go', 88, 115)
show('provider_huangguo.go', 78, 100)
show('ui_server.go', 44, 60)
show('app_catalog_cache.go', 290, 310)

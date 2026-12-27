import sys
sys.stdout.reconfigure(encoding='utf-8')
def show(path, a, b):
    print(f'=== {path} [{a+1},{b+1}] ===')
    with open(path, encoding='utf-8') as f:
        for i, line in enumerate(f):
            if a <= i <= b:
                print(f'{i+1:4d} | {line}')
show('lib/lan_file_transfer.dart', 1, 120)
show('lib/lan_file_transfer.dart', 280, 340)
show('lib/lan_download_catalog.dart', 1, 130)
show('lib/lan_sync_models.dart', 220, 260)

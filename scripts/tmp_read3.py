import sys
sys.stdout.reconfigure(encoding='utf-8')
def show(path, a, b):
    print(f'=== {path} [{a+1},{b+1}] ===')
    with open(path, encoding='utf-8') as f:
        for i, line in enumerate(f):
            if a <= i <= b:
                print(f'{i+1:4d} | {line}')
show('lib/local_store.dart', 231, 250)
show('lib/local_store.dart', 521, 545)
show('lib/lan_sync.dart', 211, 381)
show('lib/lan_sync.dart', 1, 40)

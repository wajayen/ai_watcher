import sys
sys.stdout.reconfigure(encoding='utf-8')
def show(path, a, b):
    print(f'=== {path} [{a+1},{b+1}] ===')
    with open(path, encoding='utf-8') as f:
        for i, line in enumerate(f):
            if a <= i <= b:
                print(f'{i+1:4d} | {line}')
show('lib/lan_controller.dart', 881, 1010)
show('lib/lan_controller.dart', 1131, 1200)
show('lib/local_store.dart', 180, 230)
show('lib/local_store.dart', 490, 520)

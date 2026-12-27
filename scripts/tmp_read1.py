import sys, io
sys.stdout.reconfigure(encoding='utf-8')
def show(path, a, b):
    print(f'=== {path} [{a+1},{b+1}] ===')
    with open(path, encoding='utf-8') as f:
        for i, line in enumerate(f):
            if a <= i <= b:
                print(f'{i+1:4d} | {line}')
show('lib/lan_sync.dart', 120, 210)
show('lib/lan_sync.dart', 380, 465)
show('lib/lan_controller.dart', 395, 460)
show('lib/lan_controller.dart', 838, 880)
show('lib/lan_controller.dart', 1010, 1130)

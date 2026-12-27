import sys
sys.stdout.reconfigure(encoding='utf-8')
def show(path, a, b):
    print(f'=== {path} [{a+1},{b+1}] ===')
    with open(path, encoding='utf-8') as f:
        for i, line in enumerate(f):
            if a <= i <= b:
                print(f'{i+1:4d} | {line}')
show('lib/core_bridge.dart', 805, 835)
show('lib/core_bridge.dart', 950, 1000)
show('lib/lan_controller.dart', 1, 120)
show('lib/lan_controller.dart', 120, 200)

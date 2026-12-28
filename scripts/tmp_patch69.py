import pathlib
p = pathlib.Path('lib/lan_controller.dart')
t = p.read_text(encoding='utf-8')
old = """        DateTime.now().difference(_lastAutomatic) >=
            const Duration(seconds: 10)) {"""
if t.count(old) != 1:
    old = """          DateTime.now().difference(_lastAutomatic) >=
              const Duration(seconds: 10)) {"""
assert t.count(old) == 1, f'match {t.count(old)}'
t = t.replace(old, old.replace('seconds: 10', 'seconds: 3'))

old2 = """  void _queueAutomatic() {"""
new2 = """  void _queueAutomatic({bool bypassCooldown = false}) {"""
assert t.count(old2) == 1
t = t.replace(old2, new2)

old3 = """      return;
    }
    _lastAutomatic = DateTime.now();
    final run = _run;"""
new3 = """      return;
    }
    if (!bypassCooldown &&
        DateTime.now().difference(_lastAutomatic) <
            const Duration(seconds: 3)) {
      return;
    }
    _lastAutomatic = DateTime.now();
    final run = _run;"""
assert t.count(old3) == 1
t = t.replace(old3, new3)

old4 = """    if (_leader) {
      _queueAutomatic();"""
new4 = """    if (_leader) {
      _queueAutomatic(bypassCooldown: true);"""
assert t.count(old4) == 1
t = t.replace(old4, new4)
p.write_text(t, encoding='utf-8')
print('patched cooldown 3s + flush bypass')

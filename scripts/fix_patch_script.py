import io
t = io.open('scripts/patch_season_zip.py', 'r', encoding='utf-8-sig', newline='').read()
old_block = """        old_c = old.replace('\n', '\r\n')
        new_c = new.replace('\n', '\r\n')
        n = text.count(old_c)
        if n != 1:
            raise SystemExit(f'{path}: anchor count={n} for {old_c[:60]!r}')
        text = text.replace(old_c, new_c)""".replace('\n', '\r\n')
if t.count(old_block) != 1:
    old_block = old_block.replace('\r\n', '\n')
assert t.count(old_block) == 1, t.count(old_block)
new_block = """        candidates = [old.replace('\n', '\r\n'), old]
        repls = [new.replace('\n', '\r\n'), new]
        for old_c, new_c in zip(candidates, repls):
            n = text.count(old_c)
            if n == 1:
                text = text.replace(old_c, new_c)
                break
        else:
            raise SystemExit(f'{path}: anchor not unique for {old[:60]!r}')""".replace('\n', '\r\n')
io.open('scripts/patch_season_zip.py', 'w', encoding='utf-8', newline='').write(t.replace(old_block, new_block))
print('script patched')

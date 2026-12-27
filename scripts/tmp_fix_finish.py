import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\scripts\finish_task.py")
t = p.read_text(encoding='utf-8')
old = """    print('已保存恢复版本：' + result.tag)
    print('提交：' + result.commit)
    print('源码目錄：' + str(source.resolve()))"""
new = """    def _u(msg):
        sys.stdout.buffer.write(msg.encode('utf-8', 'replace') + b'\\n')
    _u('已保存恢复版本：' + result.tag)
    _u('提交：' + result.commit)
    _u('源码目錄：' + str(source.resolve()))"""
assert old in t
t = t.replace(old, new, 1)
p.write_text(t, encoding='utf-8')
print('ok')

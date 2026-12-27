import sys, pathlib
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('native/core/app_local_discovery.go')
s = p.read_text(encoding='utf-8')
pairs = [
  ('job := nativeDownloadJob{\n', 'job := nativeDownloadJob{\n\t\t\t\tID: dramaID,\n'),
  ('index := nativeLocalEpisodeIndex(name)', 'index := nativeLocalEpisodeIndex(strings.TrimSuffix(name, filepath.Ext(name)))'),
  ('manager.jobs[dramaID] = &nativeDownloadRecord{nativeDownloadJob: job}', 'manager.jobs[dramaID] = &nativeDownloadRecord{nativeDownloadJob: job, File: name}'),
]
for old, new in pairs:
    assert s.count(old) == 1, f'not unique: {old!r}'
    s = s.replace(old, new)
p.write_text(s, encoding='utf-8')
print('ok')

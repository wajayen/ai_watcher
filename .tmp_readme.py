import pathlib, sys
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('README.md')
s = p.read_bytes().decode('utf-8')
old = '目前功能版本 `0.6.70`。'
assert s.count(old) == 1
s = s.replace(old, '目前功能版本 `0.6.80`。')
anchor = '- `0.6.70` 下載穩定度：'
assert s.count(anchor) == 1
s = s.replace(anchor, '- `0.6.80` 紅果整季一鍵下載：詳情頁新增「整季下載」按鈕，依下載偏好（含 VIP 與畫質）直接入庫全部集數（上限 500 集），略過選集彈窗並沿用既有自動略過邏輯。\n' + anchor)
p.write_bytes(s.encode('utf-8'))
print('README updated')

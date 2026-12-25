import io
p='README.md'
t=io.open(p,encoding='utf-8').read()
assert t.count('目前功能版本 `0.6.80`')==1
t=t.replace('目前功能版本 `0.6.80`','目前功能版本 `0.6.90`',1)
anchor=' - `0.6.80` 紅果整季一鍵下載'
assert t.count(anchor)==1
entry=' - `0.6.90` 黃果站源修復：站點改版將詳情連結由 /detail/ 改為 /video/，列表解析 reDetailHref、detailIDFromString 與 titleNearDetail 兼容雙路徑，補 huangguo_listing_test 回歸測試；同步 GitHub Release（APK×2＋Windows zip）。\n'
t=t.replace(anchor, entry+anchor,1)
io.open(p,'w',encoding='utf-8',newline='').write(t)
print('ok')

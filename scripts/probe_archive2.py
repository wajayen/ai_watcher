import glob, re
files = glob.glob(r'C:\Users\waja\AppData\Local\Pub\Cache\hosted\pub.dev\archive-4.3.0\lib\**\*.dart', recursive=True)
for f in files:
    s = open(f, encoding='utf-8').read()
    classes = re.findall(r'^\s*class (\w+)', s, re.M)
    if classes:
        print(f.split('archive-4.3.0')[-1], classes[:12])

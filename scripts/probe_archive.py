import glob, re
files = glob.glob(r'C:\Users\waja\AppData\Local\Pub\Cache\hosted\pub.dev\archive-4.3.0\lib\*.dart')
for f in files:
    s = open(f, encoding='utf-8').read()
    classes = re.findall(r'^class (\w+)', s, re.M)
    print(f.split('\\')[-1], classes)

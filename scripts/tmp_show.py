import sys
lines=open('lib/cast_controller.dart',encoding='utf-8').read().split('\n')
sys.stdout.buffer.write('\n'.join(lines[0:30]).encode('utf-8'))

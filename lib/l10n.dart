class SubtitleText {
  static String normalize(String value) {
    var text = value.replaceAll('\uFEFF', '');
    text = text.replaceAll('\u00A0', ' ');
    final buffer = StringBuffer();
    for (final code in text.codeUnits) {
      if (code >= 0xFF01 && code <= 0xFF5E) {
        buffer.write(String.fromCharCode(code - 0x20));
      } else {
        final traditional = _traditionalToSimplified[code];
        buffer.write(traditional ?? String.fromCharCode(code));
      }
    }
    text = buffer
        .toString()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return text;
  }

  static const _traditionalToSimplified = <int, String>{
    0x89C0: '观',
    0x8A38: '讻',
    0x6A5F: '机',
    0x9801: '页',
    0x8A0A: '讯',
    0x8CC7: '资',
    0x6A94: '档',
    0x8A9E: '语',
    0x7C21: '简',
    0x5287: '剧',
    0x5831: '报',
    0x8F09: '载',
    0x9EDE: '点',
    0x7DDA: '线',
    0x50B3: '传',
    0x8AAA: '说',
    0x958B: '开',
    0x767C: '发',
    0x6642: '时',
    0x9593: '间',
    0x9577: '长',
    0x8ECA: '车',
    0x99AC: '马',
    0x9B5A: '鱼',
    0x7BD3: '鸟',
    0x9F8D: '龙',
    0x98A8: '风',
    0x5341: '什',
    0x611B: '爱',
    0x8B93: '让',
    0x904B: '运',
    0x9032: '进',
    0x9078: '选',
    0x8CFC: '购',
    0x8CB7: '买',
    0x8CE3: '卖',
    0x8CBB: '费',
    0x50F9: '价',
    0x5EE1: '户',
    0x66F8: '书',
    0x5B78: '学',
    0x6703: '会',
    0x54E1: '员',
    0x554F: '问',
    0x984C: '题',
    0x7D50: '结',
    0x8AD6: '论',
    0x8A55: '评',
    0x7D1A: '级',
    0x983B: '频',
    0x7063: '湾',
    0x570B: '国',
    0x5340: '区',
    0x7522: '产',
    0x696D: '业',
    0x7A2E: '种',
    0x985E: '类',
    0x7D44: '组',
    0x8A2D: '设',
    0x512A: '优',
    0x8CCA: '质',
    0x7D93: '经',
    0x9A57: '验',
    0x8B49: '证',
    0x8A66: '试',
    0x932F: '错',
    0x8AA4: '误',
    0x6557: '败',
    0x820A: '旧',
    0x9072: '迟',
    0x7DE9: '缓',
    0x66AB: '暂',
    0x6A19: '标',
    0x55AE: '单',
    0x78BC: '码',
    0x7DE8: '编',
    0x865F: '号',
  };
}

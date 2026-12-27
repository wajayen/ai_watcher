/// 電影類站源把同一部電影的多條播放線路當分集回傳，顯示層改用「分流N」而不是第 N 集。
bool isMovieCategory(String category) {
  final name = category.trim();
  if (name.isEmpty) return false;
  if (name.contains('電影')) return true;
  return name.length <= 6 && name.endsWith('片');
}

String episodeStreamLabel(String category, int number) =>
    isMovieCategory(category) ? '分流$number' : '第 $number 集';

String episodeStreamRange(String category, int first, int last) =>
    isMovieCategory(category) ? '分流$first–$last' : '第 $first–$last 集';

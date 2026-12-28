import 'models.dart';

/// 電影類站源把同一部電影的多條播放線路當分集回傳，顯示層改用「分流N」而不是第 N 集。
bool isMovieCategory(String category) {
  final name = category.trim();
  if (name.isEmpty) return false;
  if (name.contains('電影')) return true;
  return name.length <= 6 && name.endsWith('片');
}

bool isMovieDrama(Drama drama) =>
    drama.movie || isMovieCategory(drama.category);

bool _isMovie(String category, bool movie) =>
    movie || isMovieCategory(category);

String episodeStreamLabel(String category, int number, {bool movie = false}) =>
    _isMovie(category, movie) ? '分流$number' : '第 $number 集';

String episodeStreamRange(
  String category,
  int first,
  int last, {
  bool movie = false,
}) => _isMovie(category, movie) ? '分流$first–$last' : '第 $first–$last 集';

String episodeStreamCountLabel(
  String category,
  int count, {
  bool movie = false,
}) => _isMovie(category, movie) ? '$count 條分流' : '$count 集';

String episodeStreamTotalLabel(
  String category,
  int count, {
  bool movie = false,
}) => _isMovie(category, movie) ? '共 $count 條分流' : '共 $count 集';

String episodeStreamStepLabel(
  String category, {
  required bool previous,
  bool movie = false,
}) => _isMovie(category, movie)
    ? (previous ? '上一條分流' : '下一條分流')
    : (previous ? '上一集' : '下一集');

String episodeStreamBoundaryLabel(
  String category, {
  required bool first,
  bool movie = false,
}) => _isMovie(category, movie)
    ? (first ? '已是第一條分流' : '已是最後一條分流')
    : (first ? '已是第一集' : '已是最後一集');

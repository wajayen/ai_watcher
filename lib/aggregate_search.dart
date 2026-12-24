import 'models.dart';

class AggregateSearchGroup {
  const AggregateSearchGroup({
    required this.source,
    required this.dramas,
    required this.successRate,
    this.warning = '',
    this.degraded = false,
  });
  final SourceSite source;
  final List<Drama> dramas;
  final double successRate;
  final String warning;
  final bool degraded;
}

class AggregateSearchSummary {
  const AggregateSearchSummary({
    required this.groups,
    required this.failedSources,
  });
  final List<AggregateSearchGroup> groups;
  final List<String> failedSources;
}

import 'package:flutter/material.dart';
import 'models.dart';
import 'movie_stream.dart';

import 'lan_controller.dart';
import 'local_store.dart';
import 'widgets.dart';

class LanConflictsScreen extends StatelessWidget {
  const LanConflictsScreen({super.key, required this.controller});
  final LanController controller;

  String _value(String field, Object? value, Drama drama) {
    if (field == 'member') return value == true ? '保留追劇' : '取消追劇';
    if (value == null) return '清除續播進度';
    final row = lanMap(value);
    if (field == 'status') {
      return switch (row['status']) {
        'planned' => '想看',
        'watching' => '在看',
        _ => row['manual'] == true ? '已看 · 手动标记' : '已看',
      };
    }
    final number = row['episode'];
    final label = number is num
        ? episodeStreamLabel(
            drama.category,
            number.toInt(),
            movie: isMovieDrama(drama),
          )
        : isMovieDrama(drama)
        ? '分流 $number'
        : '第 $number 集';
    return '$label · ${formatPosition((row['position'] as num).toDouble())}';
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller.store,
    builder: (context, _) {
      final records = controller.store.locked
          ? <LanRecord>[]
          : controller.store.lanDocument.records.values
                .where(
                  (record) =>
                      record.conflicts > 0 &&
                      controller.store.allowsSource(record.drama.source),
                )
                .toList();
      return Scaffold(
        appBar: AppBar(title: const Text('處理記錄衝突')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: records.isEmpty
                ? const Center(child: Text('沒有待處理的衝突'))
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: records.length,
                    itemBuilder: (context, index) {
                      final record = records[index];
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                record.drama.title,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              for (final field in record.fields.entries.where(
                                (field) => field.value.conflict,
                              )) ...[
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 16,
                                    bottom: 4,
                                  ),
                                  child: Text(switch (field.key) {
                                    'member' => '追劇清單',
                                    'status' => '觀看狀態',
                                    _ => '續播進度',
                                  }),
                                ),
                                for (final candidate in field.value.values)
                                  ListTile(
                                    leading: const Icon(
                                      Icons.radio_button_unchecked_rounded,
                                    ),
                                    title: Text(
                                      _value(
                                        field.key,
                                        candidate.value,
                                        record.drama,
                                      ),
                                    ),
                                    subtitle: const Text('使用這筆記錄'),
                                    onTap: () =>
                                        saveUserChange(context, () async {
                                          await controller.store
                                              .resolveLanConflict(
                                                record.id,
                                                field.key,
                                                candidate,
                                                record.hash,
                                              );
                                          controller.flush();
                                        }),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      );
    },
  );
}

import 'package:flutter/material.dart';

import 'package:nowplaying/core/theme/theme.dart';
import 'package:nowplaying/features/period_tracker/domain/period_tracker_model.dart';

class PeriodInsightsSection extends StatelessWidget {
  final List<PeriodLogModel> logs;
  final VoidCallback? onViewLogs;

  const PeriodInsightsSection({super.key, required this.logs, this.onViewLogs});

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) return const SizedBox.shrink();

    double avgLength = 28;
    if (logs.length >= 2) {
      int totalDays = 0;
      for (int i = 0; i < logs.length - 1; i++) {
        final newer = DateTime(logs[i].startDate.year, logs[i].startDate.month, logs[i].startDate.day);
        final older = DateTime(logs[i + 1].startDate.year, logs[i + 1].startDate.month, logs[i + 1].startDate.day);
        totalDays += newer.difference(older).inDays;
      }
      avgLength = totalDays / (logs.length - 1);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Insights', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (onViewLogs != null)
              TextButton.icon(
                onPressed: onViewLogs,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFE91E8C),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Text('View all logs', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                label: const Icon(Icons.chevron_right_rounded, size: 18),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onViewLogs,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Previous cycles', style: TextStyle(color: AppColors.textSecondary)),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(logs.length.toString(), style: const TextStyle(fontWeight: FontWeight.w600)),
                          if (onViewLogs != null) ...[
                            const SizedBox(width: 4),
                            const Icon(Icons.chevron_right_rounded, size: 16, color: AppColors.textTertiary),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 24),
              _InsightRow(label: 'Average cycle length', value: '${avgLength.toStringAsFixed(1)} days'),
              const Divider(height: 24),
              _InsightRow(label: 'Cycle consistency', value: logs.length < 3 ? 'Calculating...' : 'Moderate'),
            ],
          ),
        ),
      ],
    );
  }
}

class _InsightRow extends StatelessWidget {
  final String label;
  final String value;

  const _InsightRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: AppColors.textSecondary)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    );
  }
}


import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:nowplaying/core/theme/theme.dart';
import 'package:nowplaying/features/period_tracker/domain/period_tracker_model.dart';
import 'package:nowplaying/shared/data/firestore_service.dart';

const Color _kPeriodPink = Color(0xFFE91E8C);

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

Future<void> showPeriodLogSheet(
  BuildContext context, {
  required WidgetRef ref,
  required String userId,
  PeriodLogModel? existingLog,
}) {
  final settings = ref.read(periodTrackerStreamProvider(userId)).value ?? const PeriodTrackerModel();

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (sheetContext) => _PeriodLogSheet(
      defaultDurationDays: settings.periodDuration,
      existingLog: existingLog,
      onSave: (start, end) async {
        final service = ref.read(firestoreServiceProvider);
        if (existingLog != null) {
          await service.updatePeriodLog(
            userId,
            existingLog.copyWith(startDate: start, endDate: end),
          );
        } else {
          await service.addPeriodLog(
            userId,
            PeriodLogModel(id: '', startDate: start, endDate: end, createdAt: DateTime.now()),
          );
        }
      },
    ),
  );
}

class _PeriodLogSheet extends StatefulWidget {
  final int defaultDurationDays;
  final PeriodLogModel? existingLog;
  final Future<void> Function(DateTime start, DateTime end) onSave;

  const _PeriodLogSheet({
    required this.defaultDurationDays,
    required this.existingLog,
    required this.onSave,
  });

  @override
  State<_PeriodLogSheet> createState() => _PeriodLogSheetState();
}

class _PeriodLogSheetState extends State<_PeriodLogSheet> {
  late DateTime _start;
  late DateTime _end;
  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.existingLog != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingLog;
    if (existing != null) {
      _start = _dateOnly(existing.startDate);
      _end = _dateOnly(existing.endDate);
    } else {
      _start = _dateOnly(DateTime.now());
      final duration = widget.defaultDurationDays < 1 ? 1 : widget.defaultDurationDays;
      _end = _start.add(Duration(days: duration - 1));
    }
  }

  int get _durationDays => _end.difference(_start).inDays + 1;

  void _onStartPicked(DateTime date) {
    final normalized = _dateOnly(date);
    setState(() {
      _error = null;
      final previousSpan = _end.difference(_start).inDays;
      _start = normalized;
      if (_end.isBefore(_start)) {
        _end = _start.add(Duration(days: previousSpan >= 0 ? previousSpan : 0));
      }
    });
  }

  void _onEndPicked(DateTime date) {
    setState(() {
      _error = null;
      _end = _dateOnly(date);
    });
  }

  Future<void> _submit() async {
    if (_end.isBefore(_start)) {
      setState(() => _error = 'End date cannot be before start date.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.onSave(_start, _end);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Failed to save log: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = _durationDays;

    return Padding(
      padding: EdgeInsets.fromLTRB(24, 16, 24, MediaQuery.of(context).viewInsets.bottom + 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _isEditing ? 'Edit Period Log' : 'Log Period',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              if (days >= 1)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: _kPeriodPink.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$days day${days == 1 ? '' : 's'}',
                    style: const TextStyle(color: _kPeriodPink, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          PeriodDatePickerTile(label: 'Start Date', date: _start, onPick: _onStartPicked),
          const SizedBox(height: 16),
          PeriodDatePickerTile(label: 'End Date', date: _end, onPick: _onEndPicked),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: AppColors.error, fontSize: 13)),
          ],
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kPeriodPink,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: _saving ? null : _submit,
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(_isEditing ? 'Update Log' : 'Save Log'),
            ),
          ),
        ],
      ),
    );
  }
}

class PeriodDatePickerTile extends StatelessWidget {
  final String label;
  final DateTime date;
  final Function(DateTime) onPick;

  const PeriodDatePickerTile({
    super.key,
    required this.label,
    required this.date,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final now = _dateOnly(DateTime.now());
    final fiveYearsAgo = DateTime(now.year - 5, now.month, now.day);
    final initial = _dateOnly(date);
    final firstDate = initial.isBefore(fiveYearsAgo) ? initial : fiveYearsAgo;
    final lastDate = now.add(const Duration(days: 30));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
        const SizedBox(height: 8),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: initial,
              firstDate: firstDate,
              lastDate: lastDate,
            );
            if (picked != null) onPick(picked);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.surfaceHigh,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(DateFormat('MMM dd, yyyy').format(date)),
                const Icon(Icons.calendar_today_rounded, size: 18, color: AppColors.textTertiary),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class PeriodNumberPicker extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final Function(int) onChanged;

  const PeriodNumberPicker({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: value.toDouble(),
                min: min.toDouble(),
                max: max.toDouble(),
                divisions: max - min,
                activeColor: _kPeriodPink,
                label: value.toString(),
                onChanged: (v) => onChanged(v.toInt()),
              ),
            ),
            Container(
              width: 40,
              alignment: Alignment.center,
              child: Text(value.toString(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
          ],
        ),
      ],
    );
  }
}


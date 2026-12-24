import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:nowplaying/core/theme/theme.dart';
import 'package:nowplaying/features/period_tracker/domain/period_tracker_model.dart';
import 'package:nowplaying/features/period_tracker/presentation/widgets/period_dialogs.dart';
import 'package:nowplaying/features/period_tracker/presentation/widgets/period_status_widgets.dart';
import 'package:nowplaying/shared/data/firestore_service.dart';

const Color _kPeriodPink = Color(0xFFE91E8C);

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

class PeriodLogsScreen extends ConsumerStatefulWidget {
  final String userId;
  final String userName;

  const PeriodLogsScreen({super.key, required this.userId, required this.userName});

  @override
  ConsumerState<PeriodLogsScreen> createState() => _PeriodLogsScreenState();
}

class _PeriodLogsScreenState extends ConsumerState<PeriodLogsScreen> {
  final String _myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
  final Set<String> _deletingIds = {};

  bool get _isOwnTracker => _myUid == widget.userId;

  Future<void> _handleRefresh() async {
    ref.invalidate(userStreamProvider(_myUid));
    ref.invalidate(periodLogsStreamProvider(widget.userId));
    ref.invalidate(periodTrackerStreamProvider(widget.userId));
    await ref.read(periodLogsStreamProvider(widget.userId).future).catchError((_) => <PeriodLogModel>[]);
  }

  Future<void> _confirmDelete(PeriodLogModel log) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surfaceHigh,
        title: const Text('Delete Period Log?'),
        content: Text(
          'Remove ${_formatDateRange(log.startDate, log.endDate)}? This action cannot be undone.',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel', style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _deletingIds.add(log.id));
    try {
      await ref.read(firestoreServiceProvider).deletePeriodLog(widget.userId, log.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Period log deleted')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to delete log: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _deletingIds.remove(log.id));
    }
  }

  String _formatDateRange(DateTime start, DateTime end) {
    final s = _dateOnly(start);
    final e = _dateOnly(end);
    if (s == e) return DateFormat('MMM d, yyyy').format(s);
    if (s.year == e.year && s.month == e.month) {
      return '${DateFormat('MMM d').format(s)} – ${DateFormat('d, yyyy').format(e)}';
    }
    if (s.year == e.year) {
      return '${DateFormat('MMM d').format(s)} – ${DateFormat('MMM d, yyyy').format(e)}';
    }
    return '${DateFormat('MMM d, yyyy').format(s)} – ${DateFormat('MMM d, yyyy').format(e)}';
  }

  @override
  Widget build(BuildContext context) {
    final currentUserAsync = ref.watch(userStreamProvider(_myUid));
    final logsAsync = ref.watch(periodLogsStreamProvider(widget.userId));

    final currentUser = currentUserAsync.value;
    final canEdit = currentUser != null && (_isOwnTracker || currentUser.partnerId == widget.userId);

    return Scaffold(
      appBar: AppBar(
        title: Text(_isOwnTracker ? 'Period Logs' : "${widget.userName}'s Logs"),
      ),
      body: RefreshIndicator(
        onRefresh: _handleRefresh,
        child: currentUserAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => PeriodErrorState(message: e.toString()),
          data: (user) {
            final isPartner = user?.partnerId == widget.userId;
            if (!_isOwnTracker && !isPartner) {
              return const PeriodPrivacyState();
            }

            return logsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => PeriodErrorState(message: e.toString()),
              data: (logs) {
                if (logs.isEmpty) {
                  return _buildEmptyState(canEdit);
                }

                return ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
                  itemCount: logs.length,
                  itemBuilder: (context, index) {
                    final log = logs[index];
                    int? cycleLengthDays;
                    if (index < logs.length - 1) {
                      cycleLengthDays = _dateOnly(log.startDate).difference(_dateOnly(logs[index + 1].startDate)).inDays;
                    }
                    return _PeriodLogCard(
                      log: log,
                      dateRangeLabel: _formatDateRange(log.startDate, log.endDate),
                      isLatest: index == 0,
                      cycleLengthDays: cycleLengthDays,
                      canEdit: canEdit,
                      isDeleting: _deletingIds.contains(log.id),
                      onEdit: () => showPeriodLogSheet(context, ref: ref, userId: widget.userId, existingLog: log),
                      onDelete: () => _confirmDelete(log),
                    );
                  },
                );
              },
            );
          },
        ),
      ),
      floatingActionButton: canEdit && (logsAsync.value?.isNotEmpty ?? false)
          ? FloatingActionButton.extended(
              onPressed: () => showPeriodLogSheet(context, ref: ref, userId: widget.userId),
              backgroundColor: _kPeriodPink,
              icon: const Icon(Icons.add, color: Colors.white),
              label: const Text('Log Period', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            )
          : null,
    );
  }

  Widget _buildEmptyState(bool canEdit) {
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.7,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.water_drop_outlined, size: 64, color: _kPeriodPink.withValues(alpha: 0.35)),
            const SizedBox(height: 16),
            const Text('No period logs yet', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              canEdit ? 'Log a period to keep track of cycle history.' : 'No logs recorded yet.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 14),
            ),
            if (canEdit) ...[
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: () => showPeriodLogSheet(context, ref: ref, userId: widget.userId),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Log Period'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kPeriodPink,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(200, 50),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PeriodLogCard extends StatelessWidget {
  final PeriodLogModel log;
  final String dateRangeLabel;
  final bool isLatest;
  final int? cycleLengthDays;
  final bool canEdit;
  final bool isDeleting;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _PeriodLogCard({
    required this.log,
    required this.dateRangeLabel,
    required this.isLatest,
    required this.cycleLengthDays,
    required this.canEdit,
    required this.isDeleting,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final days = log.durationDays;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isLatest ? _kPeriodPink.withValues(alpha: 0.4) : AppColors.border,
          width: isLatest ? 1.2 : 0.8,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: (canEdit && !isDeleting) ? onEdit : null,
          child: Opacity(
            opacity: isDeleting ? 0.5 : 1.0,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _kPeriodPink.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.water_drop_rounded, color: _kPeriodPink, size: 20),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                dateRangeLabel,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            if (isLatest) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: _kPeriodPink.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'Latest',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: _kPeriodPink),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceHigh,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '$days day${days == 1 ? '' : 's'}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                            if (cycleLengthDays != null && cycleLengthDays! > 0)
                              Text(
                                '$cycleLengthDays-day cycle',
                                style: const TextStyle(fontSize: 12, color: AppColors.textTertiary),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (isDeleting)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else if (canEdit) ...[
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 20, color: AppColors.textSecondary),
                      tooltip: 'Edit log',
                      onPressed: onEdit,
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.error),
                      tooltip: 'Delete log',
                      onPressed: onDelete,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

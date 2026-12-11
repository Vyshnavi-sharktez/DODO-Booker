import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/alarm_sound_service.dart';
import '../../../../core/services/local_notification_service.dart';
import '../../domain/models/booking.dart';

class InstaHelpTimerWidget extends StatefulWidget {
  const InstaHelpTimerWidget({
    super.key,
    required this.booking,
    required this.onComplete,
    required this.busy,
  });

  final Booking booking;
  final VoidCallback onComplete;
  final bool busy;

  @override
  State<InstaHelpTimerWidget> createState() => _InstaHelpTimerWidgetState();
}

class _InstaHelpTimerWidgetState extends State<InstaHelpTimerWidget> {
  Timer? _ticker;
  Duration _remaining = Duration.zero;
  bool _expired = false;
  String _soundName = 'bell';

  DateTime get _endTime =>
      widget.booking.serviceStartedAt!
          .add(Duration(minutes: widget.booking.durationMinutes!));

  @override
  void initState() {
    super.initState();
    _fetchSoundName();
    _init();
  }

  Future<void> _fetchSoundName() async {
    final name = await AlarmSoundService.fetchSoundName();
    if (mounted) setState(() => _soundName = name);
  }

  void _init() {
    final remaining = _endTime.difference(DateTime.now());
    if (remaining.isNegative || remaining.inSeconds == 0) {
      _remaining = Duration.zero;
      _expired = true;
      // Fire after first frame so the widget tree is ready.
      WidgetsBinding.instance.addPostFrameCallback((_) => _onExpired());
    } else {
      _remaining = remaining;
      _startTicker();
    }
  }

  void _startTicker() {
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final remaining = _endTime.difference(DateTime.now());
      if (remaining.inSeconds <= 0) {
        _ticker?.cancel();
        setState(() {
          _remaining = Duration.zero;
          _expired = true;
        });
        _onExpired();
      } else {
        setState(() => _remaining = remaining);
      }
    });
  }

  void _onExpired() {
    // Cancel the scheduled background notification (would fire now anyway)
    // then show an immediate one so the system tray is populated.
    LocalNotificationService.cancelTimerAlarm(widget.booking.id);
    LocalNotificationService.showAlarmNotification(
      bookingId: widget.booking.id,
      bookingNumber: widget.booking.bookingNumber,
    );
    AlarmSoundService.play(_soundName);
  }

  void _stopAlarm() {
    AlarmSoundService.stop();
    LocalNotificationService.cancelTimerAlarm(widget.booking.id);
  }

  String _format(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _ticker?.cancel();
    // Do NOT stop the alarm on dispose — the alarm should keep playing
    // until the vendor explicitly acts (End Early / End Service).
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalSeconds =
        (widget.booking.durationMinutes ?? 0) * 60;
    final elapsedSeconds = totalSeconds - _remaining.inSeconds;
    final progress = totalSeconds > 0
        ? (elapsedSeconds / totalSeconds).clamp(0.0, 1.0)
        : 1.0;

    return Column(
      children: [
        // ── Timer display ────────────────────────────────────────────────
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
          decoration: BoxDecoration(
            color: _expired
                ? AppColors.error.withValues(alpha: 0.08)
                : AppColors.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _expired
                  ? AppColors.error.withValues(alpha: 0.35)
                  : AppColors.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    _expired
                        ? Icons.alarm_rounded
                        : Icons.timer_outlined,
                    size: 18,
                    color: _expired ? AppColors.error : AppColors.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _expired ? 'Time\'s Up!' : 'Time Remaining',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: _expired ? AppColors.error : AppColors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _expired ? '00:00' : _format(_remaining),
                style: theme.textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: _expired ? AppColors.error : AppColors.textPrimary,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  backgroundColor: _expired
                      ? AppColors.error.withValues(alpha: 0.15)
                      : AppColors.primary.withValues(alpha: 0.15),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    _expired ? AppColors.error : AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${widget.booking.durationMinutes} min service',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textHint,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 10),

        // ── End Service button (shown when expired) ───────────────────────
        if (_expired) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: widget.busy
                  ? null
                  : () {
                      _stopAlarm();
                      widget.onComplete();
                    },
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.success,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.check_circle_rounded, size: 18),
              label: const Text('End Service'),
            ),
          ),
          const SizedBox(height: 8),
        ],

        // ── End Early button (always shown while in_progress) ─────────────
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: widget.busy
                ? null
                : () {
                    _stopAlarm();
                    widget.onComplete();
                  },
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
              side: BorderSide(color: AppColors.border),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: const Icon(Icons.stop_circle_outlined, size: 16),
            label: const Text('End Early'),
          ),
        ),
      ],
    );
  }
}

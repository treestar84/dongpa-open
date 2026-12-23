class NotificationSettings {
  const NotificationSettings({
    required this.enabled,
    required this.dailyOrderReminder,
    required this.brokerChecklistReminder,
    required this.accountReconciliationReminder,
    required this.reminderHour,
    required this.reminderMinute,
    required this.skipWeekends,
    this.locDeadlineReminder = false,
    this.protectionAlert = false,
    this.orderResolutionAlert = false,
    this.priceStaleAlert = false,
  });

  final bool enabled;
  final bool dailyOrderReminder;
  final bool brokerChecklistReminder;
  final bool accountReconciliationReminder;
  final int reminderHour;
  final int reminderMinute;
  final bool skipWeekends;

  /// 거래일별 일반 LOC 마감 30분 전 알림. 거래일에만 예약되며, 기본
  /// 비활성(보수적 확장 — 기존 알림 항목/ID는 변경하지 않는다).
  final bool locDeadlineReminder;

  /// 서킷브레이커 등 보호 장치 발동 즉시 알림. 기본 비활성.
  final bool protectionAlert;

  /// 결과불명 주문 대사(체결/미체결 확인·미발견) 즉시 알림. 기본 비활성.
  final bool orderResolutionAlert;

  /// 동파 가격 데이터 stale 판정 즉시 알림. 기본 비활성.
  final bool priceStaleAlert;

  NotificationSettings copyWith({
    bool? enabled,
    bool? dailyOrderReminder,
    bool? brokerChecklistReminder,
    bool? accountReconciliationReminder,
    int? reminderHour,
    int? reminderMinute,
    bool? skipWeekends,
    bool? locDeadlineReminder,
    bool? protectionAlert,
    bool? orderResolutionAlert,
    bool? priceStaleAlert,
  }) => NotificationSettings(
    enabled: enabled ?? this.enabled,
    dailyOrderReminder: dailyOrderReminder ?? this.dailyOrderReminder,
    brokerChecklistReminder:
        brokerChecklistReminder ?? this.brokerChecklistReminder,
    accountReconciliationReminder:
        accountReconciliationReminder ?? this.accountReconciliationReminder,
    reminderHour: reminderHour ?? this.reminderHour,
    reminderMinute: reminderMinute ?? this.reminderMinute,
    skipWeekends: skipWeekends ?? this.skipWeekends,
    locDeadlineReminder: locDeadlineReminder ?? this.locDeadlineReminder,
    protectionAlert: protectionAlert ?? this.protectionAlert,
    orderResolutionAlert: orderResolutionAlert ?? this.orderResolutionAlert,
    priceStaleAlert: priceStaleAlert ?? this.priceStaleAlert,
  );

  static const defaults = NotificationSettings(
    enabled: false,
    dailyOrderReminder: true,
    brokerChecklistReminder: true,
    accountReconciliationReminder: false,
    reminderHour: 8,
    reminderMinute: 30,
    skipWeekends: true,
    locDeadlineReminder: false,
    protectionAlert: false,
    orderResolutionAlert: false,
    priceStaleAlert: false,
  );

  factory NotificationSettings.fromJson(
    Map<String, dynamic> json,
  ) => NotificationSettings(
    enabled: json['enabled'] as bool? ?? defaults.enabled,
    dailyOrderReminder:
        json['daily_order_reminder'] as bool? ?? defaults.dailyOrderReminder,
    brokerChecklistReminder:
        json['broker_checklist_reminder'] as bool? ??
        defaults.brokerChecklistReminder,
    accountReconciliationReminder:
        json['account_reconciliation_reminder'] as bool? ??
        defaults.accountReconciliationReminder,
    reminderHour: _coerceHour(json['reminder_hour']),
    reminderMinute: _coerceMinute(json['reminder_minute']),
    skipWeekends: json['skip_weekends'] as bool? ?? defaults.skipWeekends,
    locDeadlineReminder:
        json['loc_deadline_reminder'] as bool? ?? defaults.locDeadlineReminder,
    // 구버전 JSON에는 아래 3개 키가 없다 — 누락 시 false(기본 off 원칙).
    protectionAlert:
        json['protection_alert'] as bool? ?? defaults.protectionAlert,
    orderResolutionAlert:
        json['order_resolution_alert'] as bool? ??
        defaults.orderResolutionAlert,
    priceStaleAlert:
        json['price_stale_alert'] as bool? ?? defaults.priceStaleAlert,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'daily_order_reminder': dailyOrderReminder,
    'broker_checklist_reminder': brokerChecklistReminder,
    'account_reconciliation_reminder': accountReconciliationReminder,
    'reminder_hour': reminderHour,
    'reminder_minute': reminderMinute,
    'skip_weekends': skipWeekends,
    'loc_deadline_reminder': locDeadlineReminder,
    'protection_alert': protectionAlert,
    'order_resolution_alert': orderResolutionAlert,
    'price_stale_alert': priceStaleAlert,
  };

  String get timeLabel =>
      '${reminderHour.toString().padLeft(2, '0')}:${reminderMinute.toString().padLeft(2, '0')}';

  static int _coerceHour(Object? raw) {
    final value = raw is num ? raw.toInt() : defaults.reminderHour;
    return value.clamp(0, 23);
  }

  static int _coerceMinute(Object? raw) {
    final value = raw is num ? raw.toInt() : defaults.reminderMinute;
    return value.clamp(0, 59);
  }
}

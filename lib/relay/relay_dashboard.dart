/// Read-only, account-wide metrics. Missing or invalid fields are not zeroes.
class RelayAccountOverview {
  const RelayAccountOverview({this.email, this.balance});

  final String? email;
  final double? balance;

  factory RelayAccountOverview.fromData(Map<String, dynamic> data) {
    final email = data['email'];
    return RelayAccountOverview(
      email: email is String && email.trim().isNotEmpty ? email.trim() : null,
      balance: _number(data['balance']),
    );
  }
}

class RelayUsageOverview {
  const RelayUsageOverview({
    this.todayRequests,
    this.todayCost,
    this.todayTokens,
    this.totalTokens,
    this.averageResponseMs,
  });

  final int? todayRequests, todayTokens, totalTokens;
  final double? todayCost, averageResponseMs;

  factory RelayUsageOverview.fromData(Map<String, dynamic> data) =>
      RelayUsageOverview(
        todayRequests: _count(data['today_requests']),
        todayCost: _number(data['today_actual_cost']),
        todayTokens: _count(data['today_tokens']),
        totalTokens: _count(data['total_tokens']),
        averageResponseMs: _number(data['average_duration_ms']),
      );
}

int? _count(Object? v) => v is int && v >= 0 ? v : null;
double? _number(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

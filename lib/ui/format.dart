import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

final NumberFormat _inr0 =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final NumberFormat _inr2 =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

String inr(double v, {bool paise = false}) => (paise ? _inr2 : _inr0).format(v);

final DateFormat dayFmt = DateFormat('d MMM yyyy');
final DateFormat shortDayFmt = DateFormat('d MMM');
final DateFormat weekdayFmt = DateFormat('EEE, d MMM');

String pct(double v) => '${v.toStringAsFixed(v < 10 ? 1 : 0)}%';

/// Icon and colour per category, so the same category looks the same
/// everywhere. Unknown categories get a stable colour from their name.
({IconData icon, Color color}) categoryStyle(String category) {
  final c = category.toLowerCase();
  IconData icon = Icons.label_outline;
  if (c.contains('food')) {
    icon = Icons.restaurant;
  } else if (c.contains('grocer')) {
    icon = Icons.local_grocery_store_outlined;
  } else if (c.contains('upi') || c.contains('shops')) {
    icon = Icons.qr_code_2;
  } else if (c.contains('shopping')) {
    icon = Icons.shopping_bag_outlined;
  } else if (c.contains('fuel') || c.contains('vehicle')) {
    icon = Icons.local_gas_station_outlined;
  } else if (c.contains('medical')) {
    icon = Icons.medical_services_outlined;
  } else if (c.contains('subscription')) {
    icon = Icons.autorenew;
  } else if (c.contains('bill')) {
    icon = Icons.receipt_long_outlined;
  } else if (c.contains('entertain')) {
    icon = Icons.movie_outlined;
  } else if (c.contains('tax') || c.contains('govt')) {
    icon = Icons.account_balance_outlined;
  } else if (c.contains('bank')) {
    icon = Icons.account_balance_wallet_outlined;
  } else if (c.contains('cash')) {
    icon = Icons.payments_outlined;
  } else if (c.contains('emi')) {
    icon = Icons.event_repeat;
  } else if (c.contains('income')) {
    icon = Icons.south_west;
  } else if (c.contains('transfer')) {
    icon = Icons.swap_horiz;
  }
  const palette = <Color>[
    Color(0xFF5B8DEF), Color(0xFF2FB38A), Color(0xFFF2A03D), Color(0xFFE5677A),
    Color(0xFF8E6CEF), Color(0xFF29B6C9), Color(0xFFB8860B), Color(0xFF6D8B74),
    Color(0xFFD9733B), Color(0xFF7A8CA3),
  ];
  var h = 0;
  for (final u in category.codeUnits) {
    h = (h * 31 + u) & 0x7fffffff;
  }
  return (icon: icon, color: palette[h % palette.length]);
}

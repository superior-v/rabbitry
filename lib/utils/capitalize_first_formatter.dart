import 'package:flutter/services.dart';

/// Makes the first letter of a field upper case as the user types
/// ("needs a hutch" -> "Needs a hutch"). The rest is left as typed.
class CapitalizeFirstFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = newValue.text;
    if (t.isEmpty) return newValue;
    final first = t[0].toUpperCase();
    if (first == t[0]) return newValue;
    return newValue.copyWith(text: first + t.substring(1));
  }
}

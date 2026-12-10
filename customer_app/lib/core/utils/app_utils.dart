class AppUtils {
  AppUtils._();

  static bool isValidPhone(String phone) {
    return RegExp(r'^\+?[0-9]{10,13}$').hasMatch(phone);
  }

  static bool isValidEmail(String email) {
    return RegExp(r'^[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}$').hasMatch(email);
  }

  static String formatCurrency(double amount) {
    return '₹${amount.toStringAsFixed(2)}';
  }
}

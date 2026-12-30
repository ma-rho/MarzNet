/// How far someone is with signing up to sell. Stripe keeps their documents
/// and bank details, and MarzNet only hears how it went.
class SellerState {
  const SellerState({
    this.started = false,
    this.submitted = false,
    this.checksPassed = false,
    this.moreNeeded = false,
    this.agreed = false,
  });

  factory SellerState.read(Map<String, dynamic> data) => SellerState(
        started: data['started'] == true,
        submitted: data['submitted'] == true,
        checksPassed: data['checksPassed'] == true,
        moreNeeded: data['moreNeeded'] == true,
        agreed: data['agreed'] == true,
      );

  final bool started;

  /// Whether they reached the end of Stripe's form.
  final bool submitted;

  /// Whether Stripe is happy with them. People can buy from them once they also
  /// agreed to the rules.
  final bool checksPassed;

  /// Whether Stripe is waiting for something from them.
  final bool moreNeeded;

  /// Whether they agreed to the rules for sellers, as they are now.
  final bool agreed;
}

/// "17/5/1990" or "17.05.1990" as "1990-05-17", or null when it is no date.
String? readBirthday(String typed) {
  final match = RegExp(r'^(\d{1,2})[/. -](\d{1,2})[/. -](\d{4})$').firstMatch(typed.trim());
  if (match == null) return null;
  final [day, month, year] = [for (var i = 1; i <= 3; i++) int.parse(match[i]!)];
  final date = DateTime.utc(year, month, day);
  if (date.month != month || date.day != day || year < 1900) return null;
  return date.toIso8601String().substring(0, 10);
}

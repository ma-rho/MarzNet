import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Emails that people can turn off. The names are the ones the server checks
/// in functions/src/email/templates.ts.
enum EmailChoice {
  deliveries('Delivery updates', 'When something you bought is on its way, delayed or delivered.'),
  sales('New sales', 'When someone buys from you.'),
  payments('Payments and invoices', 'When MarzNet pays you. Invoices stay in Settings, under Earnings.');

  const EmailChoice(this.title, this.note);

  final String title;
  final String note;
}

/// Which emails the signed-in person wants. All of them, until they say so.
class EmailChoices {
  const EmailChoices();

  static DocumentReference<Map<String, dynamic>>? get _stored {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return uid == null ? null : FirebaseFirestore.instance.doc('users/$uid/private/emails');
  }

  /// The ones that are off.
  Future<Set<EmailChoice>> load() async {
    final data = (await _stored?.get())?.data();
    return {
      for (final choice in EmailChoice.values)
        if (data?[choice.name] == false) choice,
    };
  }

  Future<void> save(EmailChoice choice, {required bool on}) async {
    final stored = _stored;
    if (stored == null) throw StateError('Nobody is signed in');
    await stored.set({choice.name: on}, SetOptions(merge: true));
  }
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Where someone wants things sent. Private to them.
class Address {
  const Address({
    required this.name,
    required this.line1,
    this.line2 = '',
    required this.town,
    required this.postcode,
    this.note = '',
  });

  factory Address.read(Map<String, dynamic> data) {
    String said(String field) => data[field] is String ? data[field] as String : '';
    return Address(
      name: said('name'),
      line1: said('line1'),
      line2: said('line2'),
      town: said('town'),
      postcode: said('postcode'),
      note: said('note'),
    );
  }

  final String name;
  final String line1;
  final String line2;
  final String town;
  final String postcode;

  /// Help finding it, for a driver.
  final String note;

  String get place => [line1, line2, town, postcode].where((part) => part.isNotEmpty).join(', ');

  Map<String, dynamic> toMap() => {
        'name': name,
        'line1': line1,
        'line2': line2,
        'town': town,
        'postcode': postcode,
        'note': note,
      };
}

/// "se15 4qn" as "SE15 4QN", or null when it is no UK postcode.
String? tidyPostcode(String typed) {
  final match = RegExp(r'^([A-Z]{1,2}[0-9][A-Z0-9]?)([0-9][A-Z]{2})$')
      .firstMatch(typed.toUpperCase().replaceAll(RegExp(r'\s+'), ''));
  return match == null ? null : '${match[1]} ${match[2]}';
}

typedef SavedAddress = ({String id, Address address});

/// The signed-in person's address book. The one used last comes first.
class AddressBook {
  const AddressBook();

  CollectionReference<Map<String, dynamic>> get _mine => FirebaseFirestore.instance
      .collection('users')
      .doc(FirebaseAuth.instance.currentUser!.uid)
      .collection('addresses');

  Stream<List<SavedAddress>> watch() =>
      _mine.orderBy('usedAt', descending: true).limit(20).snapshots().map(
            (list) => [
              for (final doc in list.docs) (id: doc.id, address: Address.read(doc.data())),
            ],
          );

  /// Adds an address, or changes [id]. Returns its ID.
  Future<String> save(Address address, {String? id}) async {
    final ref = id == null ? _mine.doc() : _mine.doc(id);
    await ref.set({...address.toMap(), 'usedAt': FieldValue.serverTimestamp()});
    return ref.id;
  }

  Future<void> remove(String id) => _mine.doc(id).delete();
}

import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/plus/plus.dart' show PlusState;
import 'package:myapp/promote/boost_page.dart' show BoostChoices;
import 'package:myapp/services/location_share.dart';
import 'package:myapp/settings/cases_page.dart' show Case;
import 'package:myapp/settings/delete_account_page.dart' show AccountClosing;
import 'package:myapp/settings/held_sounds_page.dart' show HeldSound;
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/label.dart';
import 'package:myapp/shop/locker.dart';
import 'package:myapp/shop/payment.dart';
import 'package:myapp/shop/selling.dart';

/// Something MarzNet's server would not do, in words to show the person.
class ServerException implements Exception {
  const ServerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Asks MarzNet's server to do what the app may not do by itself.
class Server {
  /// Beside the database, in London. The same as in functions/src/index.ts.
  static const _region = 'europe-west2';

  static Future<Map<String, dynamic>> _call(
    String endpoint,
    Map<String, dynamic> input, {
    Duration wait = const Duration(seconds: 30),
  }) async {
    try {
      final answer = await FirebaseFunctions.instanceFor(region: _region)
          .httpsCallable(endpoint, options: HttpsCallableOptions(timeout: wait))
          .call<Map<Object?, Object?>>(input);
      return Map<String, dynamic>.from(answer.data);
    } on FirebaseFunctionsException catch (e) {
      debugPrint('$endpoint failed: ${e.code} ${e.message}');
      throw ServerException(messageFor(e.code, e.message));
    }
  }

  /// The server's own words where it chose them, and plain ones otherwise.
  @visibleForTesting
  static String messageFor(String code, String? message) {
    // Google answers in capitals when it never reached MarzNet's code.
    final chosen = message != null && message != message.toUpperCase();
    return switch (code) {
      'invalid-argument' ||
      'failed-precondition' ||
      'resource-exhausted' ||
      'unauthenticated' ||
      'permission-denied' ||
      'not-found' when chosen =>
        message,
      // Not published yet, or published in the last few minutes.
      'not-found' || 'unauthenticated' =>
        'This part of MarzNet is not ready yet. Please try again in a few minutes.',
      'unavailable' || 'deadline-exceeded' =>
        'MarzNet could not be reached. Check your connection, then try again.',
      _ => 'That did not work. Please try again.',
    };
  }

  /// Asks for something that only one part of the app needs.
  static Future<Map<String, dynamic>> ask(
    String endpoint,
    Map<String, dynamic> input, {
    Duration wait = const Duration(seconds: 70),
  }) =>
      _call(endpoint, input, wait: wait);

  /// Holds the items, and returns the page at Stripe where a browser pays.
  static Future<Uri> startCheckoutPage({
    required List<String> postIds,
    required String? addressId,
    required Map<String, String> delivery,
    required int totalPence,
    LockerChoice? locker,
  }) async {
    final answer = await _call(
      'startCheckout',
      {
        'items': postIds,
        'addressId': addressId,
        'delivery': delivery,
        'totalPence': totalPence,
        'onPage': true,
        if (locker != null) ...{'lockerId': locker.locker.id, 'mobile': locker.mobile},
      },
      wait: const Duration(minutes: 1),
    );
    return Uri.parse(answer['url'] as String);
  }

  /// Puts an item up for sale, or changes [id]. Returns its post's ID.
  static Future<String> saveListing(Map<String, dynamic> item, {String? id}) async =>
      (await _call('saveListing', {...item, if (id != null) 'id': id}))['id'] as String;

  static Future<void> setListingStatus(String id, String status) =>
      _call('setListingStatus', {'id': id, 'status': status});

  /// Turns a way of delivering on, changes it, or turns it off.
  static Future<void> saveDeliveryMethod(Map<String, dynamic> change) =>
      _call('saveDeliveryMethod', change);

  /// Where couriers collect what this seller sells.
  static Future<void> savePickup(Map<String, dynamic> pickup) => _call('savePickup', pickup);

  /// What a basket costs, and how each seller can deliver it.
  static Future<Quote> priceBasket(List<String> postIds, String? addressId) async =>
      Quote.read(await _call('getDeliveryOptions', {'items': postIds, 'addressId': addressId}));

  /// How far this person is with signing up to sell.
  static Future<SellerState> checkSelling() async =>
      SellerState.read(await _call('checkSelling', const {}));

  /// Agrees to the rules for sellers, for people who sold before there were any.
  static Future<void> agreeToSell() => _call('agreeToSell', const {});

  /// Stripe's page to sign up to sell, or to carry on. [born] is only needed
  /// the first time, as "1990-05-17".
  static Future<Uri> startSelling({String? born, bool agreed = false}) async => Uri.parse(
        (await _call(
          'startSelling',
          {if (born != null) 'born': born, if (agreed) 'agreed': true},
          wait: const Duration(minutes: 1),
        ))['url'] as String,
      );

  /// Holds the items while this person pays. [delivery] has a method's ID for
  /// each seller, and the server refuses a total that is not the real one.
  static Future<StartedPayment> startCheckout({
    required List<String> postIds,
    required String? addressId,
    required Map<String, String> delivery,
    required int totalPence,
    LockerChoice? locker,
  }) async {
    final answer = await _call(
      'startCheckout',
      {
        'items': postIds,
        'addressId': addressId,
        'delivery': delivery,
        'totalPence': totalPence,
        if (locker != null) ...{'lockerId': locker.locker.id, 'mobile': locker.mobile},
      },
      wait: const Duration(minutes: 1),
    );
    return (
      checkoutId: answer['checkoutId'] as String,
      clientSecret: answer['clientSecret'] as String,
      publicKey: answer['publicKey'] as String,
    );
  }

  /// InPost lockers near one of this person's addresses, closest first.
  static Future<List<Locker>> findLockers(String addressId) async => [
        for (final one in (await _call('findLockers', {'addressId': addressId}))['lockers'] as List)
          Locker.read(one as Map<Object?, Object?>),
      ];

  /// The label for something sold, as a PDF. Asking again gives the same one.
  static Future<ParcelLabel> makeLabel(String orderId, Handover handover) async =>
      ParcelLabel.read(
        await _call(
          'makeLabel',
          {'orderId': orderId, 'handover': handover.name},
          wait: const Duration(minutes: 1),
        ),
      );

  /// Tells the buyer that it is on the way. Couriers can have a tracking link.
  static Future<void> markSent(String orderId, {String? trackingUrl}) => _call(
        'markSent',
        {'orderId': orderId, if (trackingUrl != null) 'trackingUrl': trackingUrl},
      );

  /// Calls an order off. The buyer gets all of their money back.
  static Future<void> cancelOrder(String orderId, String reason) => _call(
        'cancelOrder',
        {'orderId': orderId, 'reason': reason},
        wait: const Duration(minutes: 1),
      );

  /// One step of a delivery the seller makes: see functions/src/local.ts.
  static Future<void> localStep(String endpoint, String orderId, [Map<String, dynamic> more = const {}]) =>
      _call(endpoint, {'orderId': orderId, ...more});

  /// A private link for someone else to make one delivery. The last one stops.
  static Future<String> makeDriverLink(String orderId) async =>
      (await _call('makeDriverLink', {'orderId': orderId}))['url'] as String;

  /// Puts a seller on the buyer's map. False when there is no need any more.
  static Future<bool> shareLocation(String orderId, Spot spot) async {
    final answer = await _call('shareLocation', {
      'orderId': orderId,
      'latitude': spot.latitude,
      'longitude': spot.longitude,
      'accuracy': spot.accuracy,
    });
    return answer['on'] == true;
  }

  /// Sends alerts to this phone, for whoever is signed in.
  static Future<void> savePhone(String token, String platform) =>
      _call('savePhone', {'token': token, 'platform': platform});

  static Future<void> forgetPhone(String token) => _call('forgetPhone', {'token': token});

  static Future<void> stopLocation(String orderId) => _call('stopLocation', {'orderId': orderId});

  /// Problems for MarzNet's staff to settle.
  static Future<List<Case>> staffCases() async {
    final cases = (await _call('staffCases', const {}))['cases'];
    return [
      if (cases is List)
        for (final one in cases.whereType<Map<Object?, Object?>>()) Case.read(one),
    ];
  }

  static Future<void> decideCase(
    String orderId,
    String outcome,
    String words, {
    bool sellerPays = true,
  }) =>
      _call(
        'decideCase',
        {'orderId': orderId, 'outcome': outcome, 'words': words, 'sellerPays': sellerPays},
        wait: const Duration(minutes: 1),
      );

  /// One photo from a delivery, for its buyer or seller.
  static Future<Uint8List> deliveryPhoto(String orderId, String photo) async => base64Decode(
        (await _call('deliveryPhoto', {'orderId': orderId, 'photo': photo}))['photo'] as String,
      );

  /// Asks the carrier for news of an order. It shows in the order itself.
  static Future<void> trackOrder(String orderId) => _call('trackOrder', {'orderId': orderId});

  /// "paid", "paying" or "closed", as Stripe tells the server.
  static Future<String> checkPayment(String checkoutId) async =>
      (await _call('checkPayment', {'checkoutId': checkoutId}))['status'] as String;

  /// Puts the items back for others, unless the payment went through.
  static Future<String> cancelCheckout(String checkoutId) async =>
      (await _call('cancelCheckout', {'checkoutId': checkoutId}))['status'] as String;

  /// Turns an uploaded recording into a sound. Long ones take a little while.
  /// Returns what it sounds like when MarzNet has to check that first.
  static Future<String?> createSound(Map<String, dynamic> sound) async {
    final like = (await _call('createSound', sound, wait: const Duration(minutes: 3)))['like'];
    return like is String ? like : null;
  }

  /// For staff: sounds that were held back or reported.
  static Future<List<HeldSound>> staffSounds() async {
    final found = await _call('staffSounds', const {});
    return [
      for (final kind in ['videos', 'sounds'])
        if (found[kind] case final List<Object?> list)
          for (final one in list.whereType<Map<Object?, Object?>>())
            HeldSound.read(one, isPost: kind == 'videos'),
    ];
  }

  /// For staff: gives a post its sound back, or keeps it silent.
  static Future<void> judgeVideo(String postId, {required bool allow}) =>
      _call('judgeVideo', {'id': postId, 'answer': allow ? 'allow' : 'keep'});

  /// The library sound for a video's own sound. The first person to ask has it
  /// made, which takes a few seconds.
  static Future<String> soundFromVideo(String postId) async =>
      (await _call('soundFromVideo', {'id': postId}, wait: const Duration(minutes: 2)))['id'] as String;

  static Future<void> shareVideoSound(String postId, {required bool on}) =>
      _call('shareVideoSound', {'id': postId, 'on': on});

  /// Asks staff to give a silenced post its sound back.
  static Future<void> askAboutVideo(String postId, String words) =>
      _call('askAboutVideo', {'id': postId, 'words': words});

  /// Puts a track that was just posted in the sound library too. Answers with
  /// the released song it sounds like, when staff have to look at it first.
  static Future<String?> trackToLibrary(String postId, String collecting) async =>
      (await _call(
        'trackToLibrary',
        {'id': postId, 'library': {'collecting': collecting}, 'confirmed': true},
        wait: const Duration(minutes: 3),
      ))['like'] as String?;

  static Future<void> changeSound(String id, Map<String, dynamic> change) =>
      _call('changeSound', {...change, 'id': id});

  /// A small copy of a whole sound, for choosing a part of it.
  static Future<Uint8List> hearSound(String id) async => base64Decode(
        (await _call('hearSound', {'id': id}, wait: const Duration(minutes: 2)))['audio'] as String,
      );

  /// Shares a post or story with a library sound, which the server joins to it.
  static Future<void> shareWithSound(String endpoint, Map<String, dynamic> post) =>
      _call(endpoint, post, wait: const Duration(minutes: 3));

  /// For staff: hides a reported sound, removes it for good or brings it back.
  static Future<void> judgeSound(String id, String status) =>
      _call('judgeSound', {'id': id, 'status': status});

  /// Lets the server notice a device this account has not used before.
  static Future<void> registerDevice(String deviceId, String platform) =>
      _call('registerDevice', {'deviceId': deviceId, 'platform': platform});

  /// Whether this account waits to be deleted, and for what.
  static Future<AccountClosing> accountClosing() async {
    final found = await _call('accountClosing', const {});
    final open = found['open'];
    int count(String name) => open is Map && open[name] is num ? (open[name] as num).toInt() : 0;
    return (
      asked: found['asked'] == true,
      open: (
        buying: count('buying'),
        selling: count('selling'),
        pence: count('pence'),
        refused: open is Map && open['refused'] == true,
      ),
    );
  }

  /// Returns whether the account is being deleted now, instead of waiting.
  static Future<bool> closeAccount() async =>
      (await _call('closeAccount', const {}, wait: const Duration(minutes: 1)))['closed'] == true;

  static Future<void> keepAccount() => _call('keepAccount', const {});

  /// Makes the account private or public. When things are still for sale it
  /// stays public and says how many, unless [unlist] takes them off sale.
  static Future<({bool isPrivate, int forSale})> setPrivate(bool on, {bool unlist = false}) async {
    final done = await _call('setPrivate', {'private': on, if (unlist) 'unlist': true});
    return (isPrivate: done['private'] == true, forSale: (done['forSale'] as num).toInt());
  }

  static Future<void> answerFollow(String uid, {required bool accept}) =>
      _call('answerFollow', {'from': uid, 'accept': accept});

  /// Leaves stars for the other person in a finished order.
  static Future<void> leaveReview(
    String orderId, {
    required int stars,
    required List<String> topics,
    required String words,
  }) =>
      _call('leaveReview', {'orderId': orderId, 'stars': stars, 'topics': topics, 'words': words});

  /// What someone can do with boosts, and how many they have.
  static Future<BoostChoices> boostChoices() async {
    final found = await _call('boostChoices', const {});
    int number(String name) => (found[name] as num?)?.toInt() ?? 0;
    return (
      open: found['open'] == true,
      daysPerCredit: number('daysPerCredit'),
      mostCredits: number('mostCredits'),
      monthly: number('monthly'),
      bought: number('bought'),
      renewsAt: switch (found['renewsAt']) {
        final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
        _ => null,
      },
      recentDevices: number('recentDevices'),
    );
  }

  /// Boosts a post, or the person's own profile without one. Returns when it ends.
  static Future<DateTime> startBoost(String id, {String? postId, required int credits}) async {
    final started = await _call('startBoost', {
      'id': id,
      'kind': postId == null ? 'profile' : 'post',
      if (postId != null) 'postId': postId,
      'credits': credits,
    });
    return DateTime.fromMillisecondsSinceEpoch((started['endAt'] as num).toInt());
  }

  /// How someone's MarzNet Plus stands, and what the page needs to sell it.
  static Future<PlusState> plusState() async => PlusState.read(await _call('plusState', const {}));

  /// Hands over what the App Store signed.
  static Future<void> confirmPurchase(String signed) =>
      _call('confirmPurchase', {'store': 'apple', 'signed': signed});

  static Future<void> saveLinks(List<({String label, String url})> links) => _call('saveLinks', {
        'links': [for (final (:label, :url) in links) {'label': label, 'url': url}],
      });

  static Future<void> stopBoost(String id) => _call('stopBoost', {'id': id});

  static Future<void> promotionSeen(List<Map<String, String>> seen) =>
      _call('promotionSeen', {'seen': seen});

  /// Which of [people] let this person tag them.
  static Future<Set<String>> canTag(List<String> people) async => {
        for (final uid in (await _call('canTag', {'people': people}))['people'] as List) '$uid',
      };

  /// Takes this person off a post, or out of what a post or comment says.
  static Future<void> takeMeOff(String postId, {bool mention = false, String? commentId}) =>
      _call('takeMeOff', {
        'what': mention ? 'mention' : 'tag',
        'postId': postId,
        if (commentId != null) 'commentId': commentId,
      });

  static Future<void> deleteSound(String id) => _call('deleteSound', {'id': id});

  static Future<void> report({
    required String kind,
    required String id,
    required String reason,
    required String details,
  }) =>
      _call('report', {'kind': kind, 'id': id, 'reason': reason, 'details': details});
}

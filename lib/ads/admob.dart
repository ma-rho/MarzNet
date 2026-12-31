import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:myapp/ads/adverts.dart';

/// Google AdMob, with Google's own test adverts only.
///
/// These numbers belong to Google and never earn anything. Real ones, together
/// with the app's own number in Info.plist and AndroidManifest.xml, go in once
/// MarzNet has an approved AdMob account and the consent message is set up.
/// https://developers.google.com/admob/flutter/test-ads
const _testAndroid = 'ca-app-pub-3940256099942544/2247696110';
const _testApple = 'ca-app-pub-3940256099942544/3986624511';

class AdMobSource implements AdvertSource {
  AdMobSource._();

  static final AdMobSource instance = AdMobSource._();

  static bool get _onPhone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  Future<bool>? _started;

  /// Google's message asks people in the UK first. Nothing else of AdMob is
  /// touched before they answered, and only once each time the app is opened.
  Future<bool> _start() => _started ??= () async {
        final asked = Completer<void>();
        ConsentInformation.instance.requestConsentInfoUpdate(
          ConsentRequestParameters(),
          () => ConsentForm.loadAndShowConsentFormIfRequired((problem) {
            if (problem != null) debugPrint('The advert question failed: ${problem.message}');
            if (!asked.isCompleted) asked.complete();
          }),
          (problem) {
            debugPrint('Could not ask about adverts: ${problem.message}');
            if (!asked.isCompleted) asked.complete();
          },
        );
        await asked.future;
        if (!await ConsentInformation.instance.canRequestAds()) return false;
        await MobileAds.instance.initialize();
        // Nothing for adults only, as anyone old enough for MarzNet can see it.
        await MobileAds.instance.updateRequestConfiguration(
          RequestConfiguration(maxAdContentRating: MaxAdContentRating.pg),
        );
        return true;
      }();

  @override
  Future<LoadedAdvert?> load({required bool dark}) async {
    if (!_onPhone || !await _start()) return null;
    final loaded = Completer<bool>();
    NativeTemplateTextStyle words(Color color, double size) =>
        NativeTemplateTextStyle(textColor: color, size: size);
    final ink = dark ? Colors.white : const Color(0xFF141413);
    final advert = NativeAd(
      adUnitId: defaultTargetPlatform == TargetPlatform.android ? _testAndroid : _testApple,
      // Without using what someone does in other apps.
      request: const AdRequest(nonPersonalizedAds: true),
      listener: NativeAdListener(
        onAdLoaded: (_) {
          if (!loaded.isCompleted) loaded.complete(true);
        },
        onAdFailedToLoad: (_, problem) {
          debugPrint('No advert came: ${problem.code}');
          if (!loaded.isCompleted) loaded.complete(false);
        },
      ),
      // Google draws it, with its own mark, AdChoices and button.
      nativeTemplateStyle: NativeTemplateStyle(
        templateType: TemplateType.medium,
        mainBackgroundColor: dark ? const Color(0xFF0B1110) : Colors.white,
        cornerRadius: 16,
        callToActionTextStyle: NativeTemplateTextStyle(
          textColor: Colors.white,
          backgroundColor: const Color(0xFF00796B),
          size: 16,
        ),
        primaryTextStyle: words(ink, 16),
        secondaryTextStyle: words(ink, 14),
        tertiaryTextStyle: words(ink, 14),
      ),
    );
    await advert.load();
    if (!await loaded.future.timeout(const Duration(seconds: 15), onTimeout: () => false)) {
      await advert.dispose();
      return null;
    }
    return LoadedAdvert(view: AdWidget(ad: advert), height: 340, dispose: advert.dispose);
  }

  @override
  Future<bool> get hasChoices async {
    if (!_onPhone) return false;
    return await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() ==
        PrivacyOptionsRequirementStatus.required;
  }

  @override
  Future<void> openChoices() => ConsentForm.showPrivacyOptionsForm((problem) {
        if (problem != null) debugPrint('Could not open advert choices: ${problem.message}');
      });
}

import 'package:myapp/shop/fees.dart';

/// One question and its answer.
typedef HelpAnswer = ({String question, String answer});

/// Questions people ask, by subject. Prices come from today's fees.
List<({String title, List<HelpAnswer> answers})> helpAnswers(Fees fees) {
  final small = fees.smallPence == 0
      ? ''
      : ' Orders under ${pounds(fees.smallUnderPence)} add ${pounds(fees.smallPence)}.';
  return [
    (
      title: 'Buying',
      answers: [
        (
          question: 'What is the buyer fee?',
          answer: '${fees.percent}% of the items, plus ${pounds(fees.fixedPence)}, plus '
              '${pounds(fees.processingPence)} for processing the order.$small It pays for '
              'holding your money safely and sorting out problems. The price you see on an item '
              'already includes it.',
        ),
        (
          question: 'When does the seller get my money?',
          answer: 'Not until you have your order. MarzNet holds your payment until 48 hours after '
              'delivery, so there is time to say if something is wrong.',
        ),
        (
          question: 'My payment did not go through',
          answer: 'You are not charged for a payment that failed. Check the card details and that '
              'your bank did not ask you to approve it, then try again. Items are held for a few '
              'minutes while you pay. If your bank shows a payment but there is no order, wait 10 '
              'minutes and look under Orders. A payment without an order goes back to you.',
        ),
        (
          question: 'Why can\u2019t I buy this item?',
          answer: '\u201cNot available to buy yet\u201d means that the seller has not finished '
              'signing up. \u201cSomeone is buying this right now\u201d clears in a few minutes if '
              'they do not pay. You can message the seller in both cases.',
        ),
        (
          question: 'How do I cancel an order?',
          answer: 'Open it under Orders and press Cancel this order. You can do this until the '
              'seller sends it, and you get everything back. After that, message the seller.',
        ),
      ],
    ),
    (
      title: 'Delivery',
      answers: [
        (
          question: 'Where is my order?',
          answer: 'Open the menu on your profile, then Live tracking. Royal Mail and InPost send '
              'updates as the parcel moves, which can take a day to start. For a local delivery '
              'you see a map while the seller or driver shares where they are.',
        ),
        (
          question: 'My order is late',
          answer: 'Look at the tracking first, then message the seller. If the date on the order '
              'has passed, press Report a problem on the order. The money stays on hold while '
              'MarzNet looks into it.',
        ),
        (
          question: 'What is the PIN on my order for?',
          answer: 'It proves that you have a local delivery. Show the QR code or say the PIN only '
              'once the item is in your hands. Nobody from MarzNet ever asks for it.',
        ),
        (
          question: 'How long will a locker keep my parcel?',
          answer: 'You have 3 days to collect it from an InPost locker. InPost sends the code to '
              'your mobile and email.',
        ),
        (
          question: 'Can I change the delivery address?',
          answer: 'Not after you have paid, and the seller cannot either. If it has not been sent, '
              'cancel it and order again with the right address.',
        ),
      ],
    ),
    (
      title: 'Problems and refunds',
      answers: [
        (
          question: 'How do I report a problem with an order?',
          answer: 'Open the order and press Report a problem, up to 48 hours after delivery. Say '
              'what is wrong, and keep the item and its packaging. The seller can give their side, '
              'then MarzNet decides. You both see the reason.',
        ),
        (
          question: 'What do I get back?',
          answer: 'A full refund is everything you paid, including the buyer fee and delivery. It '
              'goes back to the way you paid, usually within 5 to 10 working days.',
        ),
        (
          question: 'Can I send something back because I changed my mind?',
          answer: 'If you bought from a business, normally yes, within 14 days of getting it. A '
              'private person does not have to agree. The refund policy says more.',
        ),
        (
          question: 'It says \u201cOn hold while your bank checks\u201d',
          answer: 'Your bank was asked to take the payment back, so nothing moves until it '
              'decides. This can take up to three months. If that was a mistake, tell your bank '
              'and write to us.',
        ),
        (
          question: 'I think I am being scammed',
          answer: 'Do not pay outside MarzNet, and do not share codes or passwords. Report the '
              'person from their profile. If you have lost money, call your bank straight away, '
              'and tell Report Fraud, the UK police\u2019s service for this.',
        ),
      ],
    ),
    (
      title: 'Selling',
      answers: [
        (
          question: 'How do I start selling?',
          answer: 'Open the menu on your profile, then Sell on MarzNet. You must be 18 or over. '
              'Stripe checks who you are and takes your bank details. Then turn on at least one '
              'way to deliver, under Delivery options.',
        ),
        (
          question: 'What does selling cost?',
          answer: 'There is no commission, so you get your full price. '
              '${fees.payoutPence == 0 ? '' : 'One ${pounds(fees.payoutPence)} charge comes off your first payment in any month that you are paid. '}'
              'You also cover card costs if an order fails because of you.',
        ),
        (
          question: 'When am I paid?',
          answer: 'Every Friday, for orders delivered more than 48 hours before. Payments under '
              '£5 wait for your next sale, for up to 60 days. Your bank can take a few days to '
              'show it. Earnings has an invoice for each payment.',
        ),
        (
          question: 'My payment to the bank failed',
          answer: 'Open Sell on MarzNet, then Open Stripe, and check your bank details. MarzNet '
              'tries again the next Friday.',
        ),
        (
          question: 'An order says \u201cOn hold. Do not send it\u201d',
          answer: 'The buyer\u2019s bank is checking the payment, and could take it back. Keep the '
              'item until it is settled. If you have sent it already, keep your proof of posting.',
        ),
        (
          question: 'Do I have to pay tax on what I sell?',
          answer: 'Selling your own used things usually does not mean tax. Buying or making things '
              'to sell can. MarzNet has to tell HMRC about people with 30 or more sales, or more '
              'than about £1,700, in a year. GOV.UK has a free check.',
        ),
      ],
    ),
    (
      title: 'Posts, sounds and comments',
      answers: [
        (
          question: 'How do I add a sound to a post?',
          answer: 'Tap +, choose photos or a video, then Add a sound. Pick one, move the slider to '
              'the part you want, and listen. Photo posts play it when someone turns sound on.',
        ),
        (
          question: 'Which music can I use?',
          answer: 'Anything in the sound library that lets you add it, for up to 60 seconds. Music '
              'you do not have permission for is not free to use, however short the clip is. That '
              'includes songs in the background of your own videos.',
        ),
        (
          question: 'Can others use the sound in my video?',
          answer: 'Yes, in posts that do not sell anything, unless you turn that off. The switch is '
              'there when you post, and later in the menu on your video. Posts that already use it '
              'keep it.',
        ),
        (
          question: 'Why does my new video have no sound?',
          answer: 'It sounds like a released song. If you made it or have permission, open the menu '
              'on your post, choose I may use this sound, and tell us why. A person will look.',
        ),
        (
          question: 'Why did my post go quiet?',
          answer: 'Its sound was reported or removed. Your photos, video, likes and comments are '
              'still there. If the sound is cleared, it comes back by itself.',
        ),
        (
          question: 'How do I turn off comments?',
          answer: 'Open the menu on your post, then Turn off comments. Items for sale always take '
              'comments, so that buyers can ask questions.',
        ),
        (
          question: 'Someone tagged me and I do not like it',
          answer: 'Open the menu on the post, then Remove me from this post. Blocking someone stops '
              'them tagging you again. You can also choose who tags and mentions you, under '
              'Settings, How others can interact with you.',
        ),
        (
          question: 'How do I put a post at the top of my profile?',
          answer: 'Open the menu on your post, then Pin to your profile. You can pin three. Unpin '
              'is in the same place.',
        ),
        (
          question: 'Where did the buttons go in Orbit?',
          answer: 'They make way while a video plays. Tap the video to pause it, and For you, '
              'Following, the sound button and the bar to move through it come back.',
        ),
      ],
    ),
    (
      title: 'Account and safety',
      answers: [
        (
          question: 'How do I make my account private?',
          answer: 'Open Settings, then Private account. New people then have to ask to follow you. '
              'You cannot sell from a private account: orders have to finish, and things for sale '
              'come off sale first.',
        ),
        (
          question: 'How do reviews work?',
          answer: 'After an order is delivered, you and the other person can each leave 1 to 5 '
              'stars, once, within 90 days. Open the order to do it. The average shows on the '
              'profile, and a tap on it shows every review. Reviews cannot be changed, and one '
              'that breaks the rules can be reported from its menu.',
        ),
        (
          question: 'How do I change my email, password or username?',
          answer: 'Open the menu on your profile, then Settings. If you sign in with Google, change '
              'your email and password in your Google account.',
        ),
        (
          question: 'I forgot my password',
          answer: 'On the sign-in screen, type your email and choose Forgot password. Look in your '
              'spam folder if the link does not come.',
        ),
        (
          question: 'I got a message about a new sign-in',
          answer: 'If it was you, there is nothing to do. If not, change your password now. That '
              'signs out every other device.',
        ),
        (
          question: 'How do I report or block someone?',
          answer: 'Open their profile, then the menu at the top. Reports are private. If anyone is '
              'in danger, call 999 first.',
        ),
        (
          question: 'How do I delete my account?',
          answer: 'Open the menu on your profile, then Settings, then Delete account. Open orders and '
              'payments finish first, and you can change your mind until then. The law makes us keep '
              'orders and invoices for 6 years.',
        ),
      ],
    ),
    (
      title: 'Not ready yet',
      answers: [
        (
          question: 'Can I sell files, beats or songs?',
          answer: 'Not yet. You can share music and add sounds to the library, but only things that '
              'can be delivered can be sold for now.',
        ),
        (
          question: 'Can I use Evri?',
          answer: 'Not yet. Royal Mail and InPost work today, as do your own courier, local '
              'delivery and collection.',
        ),
      ],
    ),
  ];
}

/// The answers with every word of [query] in them.
List<({String title, List<HelpAnswer> answers})> searchHelp(
  List<({String title, List<HelpAnswer> answers})> groups,
  String query,
) {
  final words = [
    for (final word in query.toLowerCase().split(RegExp(r'\s+'))) if (word.isNotEmpty) word,
  ];
  return [
    for (final (:title, :answers) in groups)
      if ([
        for (final one in answers)
          if (words.every('$title ${one.question} ${one.answer}'.toLowerCase().contains)) one,
      ]
          case final found when found.isNotEmpty)
        (title: title, answers: found),
  ];
}

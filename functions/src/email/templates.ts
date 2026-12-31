/**
 * Every email MarzNet sends, apart from the two that Firebase sends itself
 * (checking an address, and resetting a password).
 *
 * Brevo fills in {{ params.x }}, and makes what people typed safe to show in
 * HTML. The server decides who gets an email and what is in it.
 */
export interface Design {
  subject: string;
  heading: string;
  /** Paragraphs. A paragraph with a missing part is left out. */
  body: { text: string; needs?: string }[];
  /** A label, then the param with its value. Missing ones are left out. */
  facts?: [string, string][];
  /** Shows the photo and name of the item. */
  item?: boolean;
  /** Shown only when there is a link. */
  button?: string;
  /** Why this person is getting it. */
  why: 'account' | 'order' | 'sale';
  /**
   * The switch that turns it off, under Settings, Notifications. Without one it
   * is always sent: receipts, refunds, decisions and anything about safety.
   */
  choice?: Choice;
}

export const choices = ['deliveries', 'sales', 'payments'] as const;
export type Choice = (typeof choices)[number];

const order: [string, string] = ['Order', 'orderNumber'];

export const designs = {
  // --- Account ---
  welcome: {
    subject: 'Welcome to MarzNet',
    heading: 'Welcome to MarzNet, {{ params.name }}',
    body: [
      { text: 'Your account is ready. Follow people you like, share photos, videos and music, and look around the Shop.' },
      { text: 'Your username is <strong>{{ params.username }}</strong>. You can change it from your profile.', needs: 'username' },
    ],
    button: 'Open MarzNet',
    why: 'account',
  },
  passwordChanged: {
    subject: 'Your MarzNet sign-in details changed',
    heading: 'Your sign-in details changed',
    body: [
      { text: 'The password or email address for your MarzNet account was changed. If that was you, there is nothing to do.' },
      { text: 'If it was not you, choose <strong>Forgot password</strong> on the sign-in screen now. That signs out every other device.' },
    ],
    facts: [['Noticed', 'when']],
    why: 'account',
  },
  deleteLink: {
    subject: 'Delete your MarzNet account',
    heading: 'Do you want to delete your account?',
    body: [
      { text: 'Someone asked on our website to delete the MarzNet account with this email address. The next page says what is deleted, before you decide.' },
      { text: 'The link works for one hour. If this was not you, do nothing, and your account stays as it is.' },
    ],
    button: 'Go on',
    why: 'account',
  },
  accountClosed: {
    subject: 'Your MarzNet account is deleted',
    heading: 'Your account is deleted',
    body: [
      { text: 'Your profile, posts, comments, sounds and messages are gone, and you can no longer sign in.' },
      { text: 'If you bought or sold anything, we keep the orders and invoices for as long as tax law asks. Our privacy policy says more.' },
      { text: 'If you did not ask for this, reply to this email now.' },
    ],
    why: 'account',
  },
  newDevice: {
    subject: 'New sign-in to your MarzNet account',
    heading: 'New sign-in to your account',
    body: [
      { text: 'Your account was opened on a device we have not seen before. If that was you, there is nothing to do.' },
      { text: 'If it was not you, choose <strong>Forgot password</strong> on the sign-in screen now. That signs out every other device.', needs: 'usesPassword' },
      { text: 'You sign in with Google, so if it was not you, change your Google password and check your Google account.', needs: 'usesGoogle' },
    ],
    facts: [['Device', 'device'], ['When', 'when']],
    why: 'account',
  },
  securityAlert: {
    subject: 'Please check your MarzNet account',
    heading: 'Please check your account',
    body: [
      { text: '{{ params.message }}', needs: 'message' },
      { text: 'MarzNet never asks for your password by email or in a message.' },
    ],
    facts: [['When', 'when']],
    why: 'account',
  },

  // --- Buying and selling ---
  orderConfirmed: {
    subject: 'Your MarzNet order is confirmed',
    heading: 'Thanks, {{ params.name }}. Your order is confirmed',
    body: [
      { text: 'We have your payment and have told the seller. This is also your receipt.' },
      { text: 'The seller is paid only after you have your order.' },
    ],
    item: true,
    facts: [
      order, ['Sold by', 'seller'], ['Items', 'itemTotal'], ['MarzNet buyer fee', 'buyerFee'],
      ['Small order fee', 'smallFee'], ['Delivery', 'deliveryPrice'],
      ['Total paid', 'total'], ['Paid with', 'paidWith'], ['Date', 'when'],
    ],
    button: 'View order',
    why: 'order',
  },
  itemSold: {
    subject: 'You sold something on MarzNet',
    heading: 'You made a sale, {{ params.name }}',
    body: [
      { text: 'The buyer has paid. Please get the order ready by <strong>{{ params.sendBy }}</strong>.', needs: 'sendBy' },
      { text: 'Your money is released after the buyer has the order.' },
    ],
    item: true,
    facts: [order, ['Delivery', 'deliveryMethod'], ['You receive', 'sellerTotal']],
    button: 'Prepare order',
    why: 'sale',
    choice: 'sales',
  },
  payoutSent: {
    subject: 'Your MarzNet payment and invoice',
    heading: 'Your payment is on its way',
    body: [
      { text: 'We have sent your earnings to your bank account. Your bank decides when they show.' },
      { text: 'MarzNet takes no commission. The monthly payment charge is taken once, from your first payment in {{ params.month }}. Your other payments this month do not have it.', needs: 'month' },
      { text: 'Each order is listed on the invoice in MarzNet: open the menu on your profile, then Earnings.' },
    ],
    facts: [
      ['Invoice', 'invoice'], ['Orders paid', 'orderCount'], ['Your sales', 'ordersTotal'], ['Monthly payment charge', 'monthlyCharge'], ['Refund and dispute costs', 'costs'],
      ['Sent to your bank', 'total'], ['Bank account ending', 'bankEnding'], ['Expected by', 'expected'],
    ],
    button: 'View earnings',
    why: 'sale',
    choice: 'payments',
  },
  refunded: {
    subject: 'Your MarzNet refund',
    heading: 'Your refund is on its way',
    body: [
      { text: 'We have refunded you to the way you paid. It can take a few working days to show.' },
      { text: 'Reason: {{ params.reason }}', needs: 'reason' },
    ],
    item: true,
    facts: [order, ['Refund', 'total'], ['To', 'paidWith']],
    button: 'View order',
    why: 'order',
  },
  settled: {
    subject: 'The problem with your MarzNet order is settled',
    heading: 'We have made a decision',
    body: [{ text: '{{ params.message }}', needs: 'message' }],
    item: true,
    facts: [order],
    button: 'View order',
    why: 'order',
  },
  disputeUpdate: {
    subject: 'Update on a problem with your MarzNet order',
    heading: 'An update on your order',
    body: [
      { text: '{{ params.message }}', needs: 'message' },
      { text: 'The money for this order stays put until the problem is settled.' },
    ],
    item: true,
    facts: [order, ['Please reply by', 'replyBy']],
    button: 'View details',
    why: 'order',
  },
  digitalPurchase: {
    subject: 'Your MarzNet download is ready',
    heading: 'Your download is ready',
    body: [
      { text: 'You asked for the files now, and agreed that this ends your right to change your mind. This email confirms it.' },
      { text: 'They are in your Purchases, where you can download them whenever you are signed in. If something is wrong with them, you can still report a problem.' },
    ],
    item: true,
    facts: [order, ['By', 'seller'], ['Licence', 'licence'], ['Total paid', 'total']],
    button: 'Open Purchases',
    why: 'order',
  },

  digitalBought: {
    subject: 'Your MarzNet purchase',
    heading: 'Thanks, {{ params.name }}. It is yours',
    body: [
      { text: 'We have your payment. This is also your receipt.' },
      { text: 'Your files and your licence are in your Purchases. You have 14 days to change your mind for a full refund, as long as you have not downloaded anything.' },
    ],
    item: true,
    facts: [order, ['By', 'seller'], ['Licence', 'licence'], ['Price', 'itemTotal'], ['MarzNet buyer fee', 'buyerFee'], ['Total paid', 'total']],
    button: 'Open Purchases',
    why: 'order',
  },
  digitalSold: {
    subject: 'You sold something on MarzNet',
    heading: 'You made a sale, {{ params.name }}',
    body: [{ text: 'There is nothing to send. Your money is held for 14 days, and joins your payment on the Friday after that.' }],
    item: true,
    facts: [order, ['You receive', 'sellerTotal']],
    button: 'See your items',
    why: 'sale',
    choice: 'sales',
  },
  decision: {
    subject: 'A decision about your MarzNet account',
    heading: 'MarzNet made a decision',
    body: [
      { text: '{{ params.message }}', needs: 'message' },
      { text: 'Our reason: {{ params.reason }}', needs: 'reason' },
      { text: 'If you think this is wrong, reply to this email. A person will look at it again.' },
    ],
    why: 'account',
  },

  // --- Delivery ---
  preparing: {
    subject: 'Your MarzNet order is being prepared',
    heading: 'Your order is being prepared',
    body: [{ text: 'The seller is getting your order ready. We will tell you when it is on its way.' }],
    item: true,
    facts: [order, ['Expected', 'expected']],
    button: 'Track order',
    why: 'order',
    choice: 'deliveries',
  },
  scheduled: {
    subject: 'Your MarzNet delivery is booked',
    heading: 'Your delivery is booked',
    body: [{ text: 'Your order is due at the time below. You can see it in the app on the day.' }],
    item: true,
    facts: [order, ['Expected', 'expected'], ['Delivered by', 'courier']],
    button: 'Track order',
    why: 'order',
    choice: 'deliveries',
  },
  outForDelivery: {
    subject: 'Your MarzNet order is out for delivery',
    heading: 'Your order is out for delivery',
    body: [
      { text: 'Your order is on its way to you.' },
      { text: 'The seller\u2019s driver will ask for the delivery PIN on your order page. Only give it once you have your order.', needs: 'usesPin' },
    ],
    item: true,
    facts: [order, ['Expected', 'expected'], ['Delivered by', 'courier'], ['Tracking number', 'trackingNumber']],
    button: 'Track order',
    why: 'order',
    choice: 'deliveries',
  },
  onTheWay: {
    subject: 'Your MarzNet order is on the way',
    heading: 'Your order is on the way',
    body: [{ text: 'The seller has sent your order. You can follow it from the order in the app: open the menu on your profile, then Orders.' }],
    item: true,
    facts: [order, ['Going to', 'locker'], ['Tracking number', 'trackingNumber']],
    button: 'Track order',
    why: 'order',
    choice: 'deliveries',
  },
  atLocker: {
    subject: 'Your MarzNet order is in your locker',
    heading: 'Your order is in your locker',
    body: [{ text: 'InPost has sent you the code that opens it, by text and email. You have 3 days to collect it.' }],
    item: true,
    facts: [order, ['Locker', 'locker']],
    button: 'View order',
    why: 'order',
    choice: 'deliveries',
  },
  saleCancelled: {
    subject: 'A MarzNet sale was cancelled',
    heading: 'The buyer cancelled their order',
    body: [
      { text: 'Please do not send it. The buyer is being refunded, and the item is back on sale.' },
      { text: 'Reason: {{ params.reason }}', needs: 'reason' },
    ],
    item: true,
    facts: [order],
    button: 'View order',
    why: 'sale',
  },
  delayed: {
    subject: 'Your MarzNet delivery is running late',
    heading: 'Your delivery is running late',
    body: [
      { text: 'Sorry, your order will arrive later than planned.' },
      { text: 'Reason: {{ params.reason }}', needs: 'reason' },
    ],
    item: true,
    facts: [order, ['New estimate', 'expected']],
    button: 'Track order',
    why: 'order',
    choice: 'deliveries',
  },
  attempted: {
    subject: 'We missed you: your MarzNet delivery',
    heading: 'Your delivery was attempted',
    body: [
      { text: 'Someone tried to deliver your order but could not hand it over.' },
      { text: 'Reason: {{ params.reason }}', needs: 'reason' },
      { text: 'Open the order to agree another day.' },
    ],
    item: true,
    facts: [order, ['Attempted', 'when']],
    button: 'Choose another day',
    why: 'order',
    choice: 'deliveries',
  },
  delivered: {
    subject: 'Your MarzNet order was delivered',
    heading: 'Your order was delivered',
    body: [
      { text: 'We hope you like it.' },
      { text: 'If something is wrong, open the order and report it by <strong>{{ params.reportBy }}</strong>. After that, the seller is paid.', needs: 'reportBy' },
    ],
    item: true,
    facts: [order, ['Delivered', 'when']],
    button: 'View order',
    why: 'order',
    choice: 'deliveries',
  },
  readyToCollect: {
    subject: 'Your MarzNet order is ready to collect',
    heading: 'Your order is ready to collect',
    body: [{ text: 'The collection address and your PIN are on the order page. Only give the PIN once you have your order.' }],
    item: true,
    facts: [order, ['Collect', 'expected']],
    button: 'See where to collect',
    why: 'order',
    choice: 'deliveries',
  },
  cancelled: {
    subject: 'Your MarzNet order was cancelled',
    heading: 'Your order was cancelled',
    body: [
      { text: 'Reason: {{ params.reason }}', needs: 'reason' },
      { text: 'We are refunding <strong>{{ params.total }}</strong> to the way you paid.', needs: 'total' },
    ],
    item: true,
    facts: [order],
    button: 'View order',
    why: 'order',
  },
} satisfies Record<string, Design>;

export type EmailName = keyof typeof designs;

const reasons = {
  account: 'You are getting this because it is about your MarzNet account.',
  order: 'You are getting this because it is about something you bought on MarzNet.',
  sale: 'You are getting this because it is about something you sold on MarzNet.',
};

const font = 'font-family:-apple-system,BlinkMacSystemFont,\'Segoe UI\',Roboto,Helvetica,Arial,sans-serif;';
const when = (param: string | undefined, html: string) =>
  param ? `{% if params.${param} %}${html}{% endif %}` : html;

/** A whole email. Tables and inline styles, because Outlook needs them. */
export function emailHtml(design: Design, logoUrl: string): string {
  const body = design.body.map(({ text, needs }) =>
    when(needs, `<p class="ink" style="margin:0 0 16px;font-size:16px;line-height:24px;color:#0f1716;">${text}</p>`)).join('\n');
  const item = design.item
    ? when('itemName', `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:8px 0 20px;"><tr>
${when('itemPhoto', `<td width="88" valign="top"><img src="{{ params.itemPhoto }}" width="72" height="72" alt="" style="display:block;width:72px;height:72px;object-fit:cover;border-radius:10px;"></td>`)}
<td valign="middle" class="ink" style="font-size:16px;line-height:22px;color:#0f1716;"><strong>{{ params.itemName }}</strong>${when('itemNote', '<br><span class="quiet" style="font-size:14px;color:#5c6b68;">{{ params.itemNote }}</span>')}</td>
</tr></table>`)
    : '';
  const facts = design.facts?.length
    ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0 0 20px;">
${design.facts.map(([label, param]) => when(param, `<tr><td class="quiet line" valign="top" style="padding:10px 12px 10px 0;border-top:1px solid #e3e9e7;font-size:14px;line-height:20px;color:#5c6b68;">${label}</td><td class="ink line" valign="top" align="right" style="padding:10px 0;border-top:1px solid #e3e9e7;font-size:14px;line-height:20px;color:#0f1716;"><strong>{{ params.${param} }}</strong></td></tr>`)).join('\n')}
</table>`
    : '';
  const button = design.button
    ? when('link', `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:4px 0 20px;"><tr><td bgcolor="#fc5343" style="border-radius:26px;"><a href="{{ params.link }}" style="display:inline-block;padding:15px 28px;font-size:16px;line-height:20px;font-weight:700;color:#470112;text-decoration:none;">${design.button}</a></td></tr></table>`)
    : '';
  return `<!doctype html>
<html lang="{{ params.language }}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<title>${design.subject}</title>
<style>
@media (prefers-color-scheme: dark) {
  .page { background: #0b1110 !important; }
  .card { background: #17201e !important; }
  .ink { color: #eef4f2 !important; }
  .quiet { color: #9aaaa6 !important; }
  .line { border-color: #25302d !important; }
}
@media (max-width: 480px) { .card { padding: 24px 20px !important; } }
</style>
</head>
<body class="page" style="margin:0;padding:0;background:#f1f5f4;${font}">
<table role="presentation" class="page" width="100%" cellpadding="0" cellspacing="0" style="background:#f1f5f4;"><tr><td align="center" style="padding:28px 12px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;${font}">
<tr><td style="padding:0 4px 18px;"><table role="presentation" cellpadding="0" cellspacing="0"><tr>
<td><img src="${logoUrl}" width="40" height="40" alt="" style="display:block;"></td>
<td class="ink" style="padding-left:10px;font-size:20px;font-weight:800;color:#0f1716;">MarzNet</td>
</tr></table></td></tr>
<tr><td class="card" style="background:#ffffff;border-radius:16px;padding:32px;">
<h1 class="ink" style="margin:0 0 16px;font-size:24px;line-height:31px;font-weight:800;color:#0f1716;">${design.heading}</h1>
${body}
${item}
${facts}
${button}
</td></tr>
<tr><td class="quiet" style="padding:20px 4px 0;font-size:13px;line-height:20px;color:#5c6b68;">
${reasons[design.why]}${design.choice ? ' You can turn these emails off in MarzNet, under Settings, Notifications.' : ''}${when('support', '<br>Need help? Write to <a href="mailto:{{ params.support }}" class="quiet" style="color:#5c6b68;">{{ params.support }}</a>.')}
</td></tr>
</table>
</td></tr></table>
</body>
</html>`;
}

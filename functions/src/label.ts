import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore, type DocumentData } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { projectID } from 'firebase-functions/params';
import { live, type Packed } from './delivery.js';
import { endpoint } from './endpoint.js';
import { id, oneOf } from './input.js';
import { cancelLabel, mayStart } from './orders.js';
import { pickupOf, type Pickup } from './pickup.js';
import { livePrice, measured, sendcloud, shippingKey, type LiveMethod } from './shipping.js';

/** The seller takes it somewhere, or the carrier comes for it. */
const handovers = ['dropoff', 'pickup'] as const;

/** Sendcloud's free label, which no carrier takes. Real ones cost money, so only the live app makes them. */
const testCode = 'sendcloud:letter';

interface To { name: string; line1: string; line2?: string; town: string; postcode: string }
interface Shipment {
  id?: unknown;
  errors?: unknown[] | null;
  parcels?: {
    id?: unknown;
    status?: { code?: unknown };
    tracking_number?: unknown;
    tracking_url?: unknown;
    label_file?: unknown;
  }[];
}

const abroad = (phone: string) => `+44${phone.slice(1)}`;
const address = ({ name, line1, line2, town, postcode }: To) => ({
  name, address_line_1: line1, ...(line2 && { address_line_2: line2 }), city: town, postal_code: postcode, country_code: 'GB',
});

/** What Sendcloud needs to make a label. Everything about the buyer comes from the paid checkout. */
export function shipmentFor({ code, reference, number, from, to, parcel, locker, mobile, email }: {
  code: string; reference: string; number: string; from: Pickup; to: To; parcel: Packed;
  locker: string | null; mobile: string | null; email: string | null;
}) {
  return {
    label_details: { mime_type: 'application/pdf', dpi: 72 },
    from_address: { ...address(from), phone_number: abroad(from.phone) },
    to_address: { ...address(to), ...(mobile && { phone_number: abroad(mobile) }), ...(email && { email }) },
    ...(locker && { to_service_point: { id: locker } }),
    ship_with: { type: 'shipping_option_code', properties: { shipping_option_code: code } },
    order_number: number,
    // Asking twice with the same one gives the same label, and costs nothing more.
    external_reference_id: reference,
    parcels: [measured(parcel)],
  };
}

async function printed(parcelId: string): Promise<string> {
  const response = await sendcloud(`/parcels/${parcelId}/documents/label?paper_size=A6`, undefined, 'application/pdf');
  if (!response.ok) throw new Error(`Sendcloud answered ${response.status} to a label`);
  return Buffer.from(await response.arrayBuffer()).toString('base64');
}

/** Makes the label for something sold, or gives the same one again. */
export const makeLabel = endpoint(async (uid, input) => {
  const handover = oneOf(input.handover, handovers, 'Choose how you send it.');
  const db = getFirestore();
  const ref = db.doc(`orders/${id(input.orderId)}`);
  const order = (await ref.get()).data();
  if (order?.sellerId !== uid) throw new HttpsError('not-found', 'That order could not be found.');
  const method = order.delivery.method as LiveMethod;
  if (!(live as readonly string[]).includes(method)) throw new HttpsError('failed-precondition', 'You arrange the delivery of this one yourself.');
  if (order.status !== 'paid') throw new HttpsError('failed-precondition', 'This order cannot be sent now.');
  mayStart(order);
  if (handover === 'pickup' && method !== 'royal_mail') {
    throw new HttpsError('failed-precondition', 'InPost does not pick up from your home. Drop it at any InPost locker.');
  }
  const test = projectID.value() !== 'marznet-live';
  try {
    if (order.label?.parcelId) {
      if (order.handover !== handover) await ref.update({ handover });
      return { pdf: await printed(order.label.parcelId), test, trackingNumber: order.tracking?.number ?? null };
    }
    return { ...await make(ref.id, order, method, handover, test), test };
  } catch (error) {
    if (error instanceof HttpsError) throw error;
    console.error(`No label for order ${ref.id}:`, error instanceof Error ? error.message : 'unknown');
    throw new HttpsError('failed-precondition', 'The label could not be made. Please try again soon.');
  }
}, { secrets: [shippingKey], timeoutSeconds: 60 });

async function make(orderId: string, order: DocumentData, method: LiveMethod, handover: string, test: boolean) {
  const db = getFirestore();
  const [checkout, pickup, buyer] = await Promise.all([
    db.doc(`checkouts/${order.checkoutId}`).get(), pickupOf(order.sellerId).get(), getAuth().getUser(order.buyerId).catch(() => null),
  ]);
  const from = pickup.data() as Pickup | undefined;
  if (!from) throw new HttpsError('failed-precondition', 'Add your address first, in Settings under Delivery options.');
  const { address: to, mobile } = checkout.data()!;
  const parcel = order.parcel as Packed;
  // The service may have a new price or name since it was bought.
  const code = test ? testCode : (await livePrice(method, from, to, parcel))?.code;
  if (!code) throw new Error(`${method} no longer takes this parcel`);
  const toLocker = method === 'inpost' && !test;
  const tries = order.labelTries ?? 0;
  const response = await sendcloud('/shipments/announce', shipmentFor({
    code, reference: `${orderId}-${tries}`, number: order.number, from, to,
    // The test label is a letter, so it only takes something light.
    parcel: test ? { size: 'letter', grams: 100 } : parcel,
    locker: toLocker ? order.locker.id : null,
    mobile: toLocker ? mobile : null,
    // InPost sends the code that opens the locker.
    email: toLocker ? buyer?.email ?? null : null,
  }));
  // 409 is the label from an earlier try whose answer got lost.
  if (!response.ok && response.status !== 409) {
    const { errors } = await response.json().catch(() => ({})) as { errors?: { code?: unknown; source?: { pointer?: unknown } }[] };
    throw new Error(`Sendcloud answered ${response.status}: ${(errors ?? []).map((one) => `${one.code} ${one.source?.pointer ?? ''}`).join(', ')}`);
  }
  const { data } = await response.json() as { data?: Shipment };
  const made = data?.parcels?.[0];
  if (!made?.id || made.status?.code === 'ANNOUNCEMENT_FAILED') {
    // A new reference, or the next try would find this failure again.
    await db.doc(`orders/${orderId}`).update({ labelTries: tries + 1 });
    throw new Error(`the carrier refused it (${JSON.stringify(made?.status?.code ?? 'no parcel')})`);
  }
  const trackingNumber = typeof made.tracking_number === 'string' && made.tracking_number ? made.tracking_number : null;
  const url = typeof made.tracking_url === 'string' && made.tracking_url.startsWith('https://') ? made.tracking_url : null;
  const ref = db.doc(`orders/${orderId}`);
  const wanted = await db.runTransaction(async (transaction) => {
    if ((await transaction.get(ref)).data()?.status !== 'paid') return false;
    transaction.update(ref, {
      label: { shipmentId: String(data!.id), parcelId: String(made.id), madeAt: FieldValue.serverTimestamp() },
      tracking: trackingNumber ? { number: trackingNumber, url } : {},
      handover,
    });
    return true;
  });
  if (!wanted) {
    // It was cancelled while the label was being made.
    await cancelLabel(String(data!.id));
    throw new HttpsError('failed-precondition', 'This order was cancelled. Do not send it.');
  }
  return { pdf: typeof made.label_file === 'string' && made.label_file ? made.label_file : await printed(String(made.id)), trackingNumber };
}

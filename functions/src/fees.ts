import { getFirestore } from 'firebase-admin/firestore';

/** What MarzNet charges. The app has the same launch fees in lib/shop/fees.dart. */
export interface Fees {
  /** The buyer pays a share of the items, */
  percent: number;
  /** a fixed part, */
  fixedPence: number;
  /** a part for processing the order, */
  processingPence: number;
  /** and this on an order whose items come to less than [smallUnderPence]. */
  smallPence: number;
  smallUnderPence: number;
  /** The seller pays this once, in any month they are paid. It covers what Stripe charges for that. */
  payoutPence: number;
}

/** Used until settings/fees says otherwise. */
export const launchFees: Fees = {
  percent: 5, fixedPence: 49, processingPence: 49, smallPence: 30, smallUnderPence: 500, payoutPence: 125,
};

export function readFees(stored: Record<string, unknown> | undefined): Fees {
  const number = (value: unknown, most: number) =>
    typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= most ? value : undefined;
  const pence = (value: unknown, most: number) => (Number.isInteger(value) ? number(value, most) : undefined);
  const percent = number(stored?.percent, 50);
  const fixedPence = pence(stored?.fixedPence, 1000);
  // Half a change would be a mistake, so it is all or nothing.
  if (percent === undefined || fixedPence === undefined) return launchFees;
  // Settings from before a fee existed do not have it.
  const or = (name: 'processingPence' | 'smallPence' | 'smallUnderPence' | 'payoutPence', most: number) =>
    pence(stored?.[name], most) ?? launchFees[name];
  return {
    percent, fixedPence, processingPence: or('processingPence', 1000), smallPence: or('smallPence', 1000),
    smallUnderPence: or('smallUnderPence', 5000), payoutPence: or('payoutPence', 1000),
  };
}

export const smallFee = (itemsPence: number, { smallPence, smallUnderPence }: Fees) => (itemsPence < smallUnderPence ? smallPence : 0);

/** Everything a buyer pays MarzNet on one seller's part of an order. */
export const buyerFee = (itemsPence: number, fees: Fees) =>
  Math.round((itemsPence * fees.percent) / 100) + fees.fixedPence + fees.processingPence + smallFee(itemsPence, fees);

/** Today's fees. Writes them down the first time, so they can be changed in the console. */
export async function currentFees(): Promise<Fees> {
  const ref = getFirestore().doc('settings/fees');
  const stored = await ref.get();
  if (!stored.exists) {
    await ref.create({ ...launchFees }).catch(() => { /* Somebody else just did. */ });
  }
  return readFees(stored.data());
}

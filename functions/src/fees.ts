import { getFirestore } from 'firebase-admin/firestore';

/** What a buyer pays MarzNet on each order: a share of the items, a fixed part, and more when it is posted. */
export interface Fees {
  percent: number;
  fixedPence: number;
  /** Added to Royal Mail and InPost's price, for making the label and handling the parcel. */
  postagePence: number;
}

/** Used until settings/fees says otherwise. The app has the same in lib/shop/fees.dart. */
export const launchFees: Fees = { percent: 5, fixedPence: 49, postagePence: 99 };

export function readFees(stored: Record<string, unknown> | undefined): Fees {
  const number = (value: unknown, most: number) =>
    typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= most ? value : undefined;
  const percent = number(stored?.percent, 50);
  const fixedPence = number(stored?.fixedPence, 1000);
  // Half a change would be a mistake, so it is all or nothing.
  if (percent === undefined || fixedPence === undefined || !Number.isInteger(fixedPence)) return launchFees;
  // Saved settings from before this fee do not have it.
  const postagePence = number(stored?.postagePence, 1000);
  return { percent, fixedPence, postagePence: Number.isInteger(postagePence) ? postagePence! : launchFees.postagePence };
}

export const buyerFee = (itemsPence: number, { percent, fixedPence }: Pick<Fees, 'percent' | 'fixedPence'>) =>
  Math.round((itemsPence * percent) / 100) + fixedPence;

/** Today's fees. Writes them down the first time, so they can be changed in the console. */
export async function currentFees(): Promise<Fees> {
  const ref = getFirestore().doc('settings/fees');
  const stored = await ref.get();
  if (!stored.exists) {
    await ref.create({ ...launchFees }).catch(() => { /* Somebody else just did. */ });
  }
  return readFees(stored.data());
}

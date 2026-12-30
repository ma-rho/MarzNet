import type { DocumentData } from 'firebase-admin/firestore';

/** Changes with the rules on the Selling page, in lib/shop/earnings_page.dart. */
export const sellerTerms = 1;

/** Whether a seller, by their private record, agreed to the rules as they are now. */
export const hasAgreed = (seller: DocumentData | undefined) => seller?.terms?.version === sellerTerms;

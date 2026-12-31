import { InputError, id, oneOf, text, type Input } from './input.js';

export const reportKinds = ['post', 'person', 'sound', 'review', 'digital'] as const;

// The app has the same list in lib/widgets/report_sheet.dart.
export const reasons = [
  'scam', 'fake_item', 'not_allowed', 'harassment', 'hate', 'nudity', 'violence', 'self_harm',
  'copyright', 'spam', 'other',
] as const;

export const reportsADay = 30;

export function readReport(input: Input) {
  const report = {
    kind: oneOf(input.kind, reportKinds, 'That cannot be reported.'),
    subjectId: id(input.id),
    reason: oneOf(input.reason, reasons, 'Choose a reason.'),
    details: text(input.details, 1000, 'details'),
  };
  if (report.reason === 'other' && report.details === '') {
    throw new InputError('Tell us what is wrong.');
  }
  return report;
}

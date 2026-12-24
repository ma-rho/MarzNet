/** Something the person can put right. The app shows the message as it is. */
export class InputError extends Error {}

/** What the app sent, before anything in it has been checked. */
export type Input = Record<string, unknown>;

export function asInput(value: unknown): Input {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    throw new InputError('Something was missing. Please try again.');
  }
  return value as Input;
}

/** Text without spaces around it, or '' when it was left out. */
export function text(value: unknown, limit: number, name: string): string {
  if (value === undefined || value === null) return '';
  if (typeof value !== 'string') throw new InputError(`Check the ${name}.`);
  const clean = value.trim();
  if ([...clean].length > limit) {
    throw new InputError(`The ${name} can be up to ${limit} characters.`);
  }
  return clean;
}

export function oneOf<T extends string>(value: unknown, allowed: readonly T[], problem: string): T {
  if (!allowed.includes(value as T)) throw new InputError(problem);
  return value as T;
}

export function whole(value: unknown, min: number, max: number, problem: string): number {
  if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) {
    throw new InputError(problem);
  }
  return value;
}

/** A database ID, never a path. */
export function id(value: unknown): string {
  if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new InputError('That could not be found.');
  }
  return value;
}

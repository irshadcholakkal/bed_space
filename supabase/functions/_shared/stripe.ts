import Stripe from 'npm:stripe@17.7.0';
import { required } from './backend.ts';

/// API version pinned so Stripe changes never alter webhook payloads
/// unexpectedly. Upgrade deliberately, together with the SDK.
export const STRIPE_API_VERSION = '2025-02-24.acacia';

export function stripeClient() {
  const key = required('STRIPE_SECRET_KEY');
  if (!/^(sk|rk)_(test|live)_/.test(key)) throw new Error('Invalid Stripe secret key');
  return new Stripe(key, {
    apiVersion: STRIPE_API_VERSION,
    httpClient: Stripe.createFetchHttpClient(),
    maxNetworkRetries: 2,
  });
}

export const cryptoProvider = Stripe.createSubtleCryptoProvider();

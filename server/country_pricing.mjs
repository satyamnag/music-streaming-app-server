// Country -> yearly price, generated from the 15 Dec 2026 pricing workbook
// ("Soulful_Bhakti_Country_Pricing_Cleaned_15_Dec_2026.xlsx").
//
// This is the server-side twin of the web app's libs/countryPricing.ts. Both are
// generated from the same workbook, so the price that is displayed and the plan
// that is charged come from identical numbers. Regenerate them together.
//
// local price = round(USD 10 x USD->local FX x (1 + VAT%), currency precision)
// India is fixed at INR 120 regardless of FX or tax.
// Argentina (ARS) and Georgia (GEL) are billed in USD 10.00: Razorpay does not
// support those two currencies.

export const DEFAULT_VISITOR_COUNTRY = 'IN'
export const BASE_COUNTRY = 'US'

export const COUNTRY_PRICING = Object.freeze({
  AE: {"name": "United Arab Emirates", "currency": "AED", "units": 38.56, "decimals": 2, "subunits": 3856},
  AR: {"name": "Argentina", "currency": "USD", "units": 10, "decimals": 2, "subunits": 1000},
  AT: {"name": "Austria", "currency": "EUR", "units": 11.16, "decimals": 2, "subunits": 1116},
  AU: {"name": "Australia", "currency": "AUD", "units": 17.02, "decimals": 2, "subunits": 1702},
  AZ: {"name": "Azerbaijan", "currency": "AZN", "units": 17.01, "decimals": 2, "subunits": 1701},
  BD: {"name": "Bangladesh", "currency": "BDT", "units": 1434.95, "decimals": 2, "subunits": 143495},
  BE: {"name": "Belgium", "currency": "EUR", "units": 11.25, "decimals": 2, "subunits": 1125},
  BG: {"name": "Bulgaria", "currency": "EUR", "units": 11.16, "decimals": 2, "subunits": 1116},
  BH: {"name": "Bahrain", "currency": "USD", "units": 11.0, "decimals": 2, "subunits": 1100},
  BM: {"name": "Bermuda", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  BO: {"name": "Bolivia", "currency": "BOB", "units": 120.54, "decimals": 2, "subunits": 12054},
  BR: {"name": "Brazil", "currency": "BRL", "units": 57.63, "decimals": 2, "subunits": 5763},
  CA: {"name": "Canada", "currency": "CAD", "units": 14.42, "decimals": 2, "subunits": 1442},
  CH: {"name": "Switzerland", "currency": "CHF", "units": 8.66, "decimals": 2, "subunits": 866},
  CI: {"name": "Côte d’Ivoire", "currency": "XOF", "units": 7198, "decimals": 0, "subunits": 7198},
  CL: {"name": "Chile", "currency": "CLP", "units": 12175, "decimals": 0, "subunits": 12175},
  CM: {"name": "Cameroon", "currency": "XAF", "units": 7274, "decimals": 0, "subunits": 7274},
  CO: {"name": "Colombia", "currency": "COP", "units": 34942, "decimals": 0, "subunits": 3494200},
  CR: {"name": "Costa Rica", "currency": "CRC", "units": 4442, "decimals": 0, "subunits": 444200},
  CY: {"name": "Cyprus", "currency": "EUR", "units": 11.07, "decimals": 2, "subunits": 1107},
  CZ: {"name": "Czechia", "currency": "CZK", "units": 275.89, "decimals": 2, "subunits": 27589},
  DE: {"name": "Germany", "currency": "EUR", "units": 11.07, "decimals": 2, "subunits": 1107},
  DK: {"name": "Denmark", "currency": "DKK", "units": 86.9, "decimals": 2, "subunits": 8690},
  DZ: {"name": "Algeria", "currency": "DZD", "units": 1391, "decimals": 0, "subunits": 139100},
  EC: {"name": "Ecuador", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  EE: {"name": "Estonia", "currency": "EUR", "units": 11.53, "decimals": 2, "subunits": 1153},
  EG: {"name": "Egypt", "currency": "EGP", "units": 619, "decimals": 0, "subunits": 61900},
  ES: {"name": "Spain", "currency": "EUR", "units": 11.25, "decimals": 2, "subunits": 1125},
  ET: {"name": "Ethiopia", "currency": "ETB", "units": 1612, "decimals": 0, "subunits": 161200},
  FI: {"name": "Finland", "currency": "EUR", "units": 11.67, "decimals": 2, "subunits": 1167},
  FM: {"name": "Micronesia", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  FR: {"name": "France", "currency": "EUR", "units": 11.16, "decimals": 2, "subunits": 1116},
  GB: {"name": "United Kingdom", "currency": "GBP", "units": 9.33, "decimals": 2, "subunits": 933},
  GE: {"name": "Georgia", "currency": "USD", "units": 10, "decimals": 2, "subunits": 1000},
  GH: {"name": "Ghana", "currency": "GHS", "units": 144.27, "decimals": 2, "subunits": 14427},
  GI: {"name": "Gibraltar", "currency": "GBP", "units": 7.78, "decimals": 2, "subunits": 778},
  GR: {"name": "Greece", "currency": "EUR", "units": 11.53, "decimals": 2, "subunits": 1153},
  HK: {"name": "Hong Kong", "currency": "HKD", "units": 78.33, "decimals": 2, "subunits": 7833},
  HR: {"name": "Croatia", "currency": "EUR", "units": 11.62, "decimals": 2, "subunits": 1162},
  HU: {"name": "Hungary", "currency": "HUF", "units": 4350, "decimals": 0, "subunits": 435000},
  ID: {"name": "Indonesia", "currency": "IDR", "units": 184341, "decimals": 0, "subunits": 18434100},
  IE: {"name": "Ireland", "currency": "EUR", "units": 11.44, "decimals": 2, "subunits": 1144},
  IL: {"name": "Israel", "currency": "ILS", "units": 33.39, "decimals": 2, "subunits": 3339},
  IN: {"name": "India", "currency": "INR", "units": 120, "decimals": 0, "subunits": 12000},
  IQ: {"name": "Iraq", "currency": "IQD", "units": 15193, "decimals": 0, "subunits": 15193000},
  IT: {"name": "Italy", "currency": "EUR", "units": 11.34, "decimals": 2, "subunits": 1134},
  JO: {"name": "Jordan", "currency": "JOD", "units": 7.09, "decimals": 3, "subunits": 7090},
  JP: {"name": "Japan", "currency": "JPY", "units": 1779, "decimals": 0, "subunits": 1779},
  KE: {"name": "Kenya", "currency": "KES", "units": 1511, "decimals": 0, "subunits": 151100},
  KH: {"name": "Cambodia", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  KR: {"name": "South Korea", "currency": "KRW", "units": 14572, "decimals": 0, "subunits": 14572},
  KW: {"name": "Kuwait", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  KY: {"name": "Cayman Islands", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  KZ: {"name": "Kazakhstan", "currency": "KZT", "units": 5455, "decimals": 0, "subunits": 545500},
  LI: {"name": "Liechtenstein", "currency": "CHF", "units": 9.36, "decimals": 2, "subunits": 936},
  LK: {"name": "Sri Lanka", "currency": "LKR", "units": 3332, "decimals": 0, "subunits": 333200},
  LT: {"name": "Lithuania", "currency": "EUR", "units": 11.25, "decimals": 2, "subunits": 1125},
  LU: {"name": "Luxembourg", "currency": "EUR", "units": 10.88, "decimals": 2, "subunits": 1088},
  LV: {"name": "Latvia", "currency": "EUR", "units": 11.25, "decimals": 2, "subunits": 1125},
  MA: {"name": "Morocco", "currency": "MAD", "units": 122.67, "decimals": 2, "subunits": 12267},
  MC: {"name": "Monaco", "currency": "EUR", "units": 11.16, "decimals": 2, "subunits": 1116},
  MM: {"name": "Myanmar (Burma)", "currency": "MMK", "units": 21038, "decimals": 0, "subunits": 2103800},
  MN: {"name": "Mongolia", "currency": "MNT", "units": 35834, "decimals": 0, "subunits": 3583400},
  MO: {"name": "Macao", "currency": "MOP", "units": 80.68, "decimals": 2, "subunits": 8068},
  MX: {"name": "Mexico", "currency": "MXN", "units": 230.34, "decimals": 2, "subunits": 23034},
  MY: {"name": "Malaysia", "currency": "MYR", "units": 45.08, "decimals": 2, "subunits": 4508},
  NG: {"name": "Nigeria", "currency": "NGN", "units": 14912, "decimals": 0, "subunits": 1491200},
  NL: {"name": "Netherlands", "currency": "EUR", "units": 11.25, "decimals": 2, "subunits": 1125},
  NO: {"name": "Norway", "currency": "NOK", "units": 125.53, "decimals": 2, "subunits": 12553},
  NZ: {"name": "New Zealand", "currency": "NZD", "units": 21.48, "decimals": 2, "subunits": 2148},
  OM: {"name": "Oman", "currency": "USD", "units": 10.5, "decimals": 2, "subunits": 1050},
  PA: {"name": "Panama", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  PE: {"name": "Peru", "currency": "PEN", "units": 34.75, "decimals": 2, "subunits": 3475},
  PH: {"name": "Philippines", "currency": "PHP", "units": 719, "decimals": 0, "subunits": 71900},
  PK: {"name": "Pakistan", "currency": "PKR", "units": 2768, "decimals": 0, "subunits": 276800},
  PL: {"name": "Poland", "currency": "PLN", "units": 51.1, "decimals": 2, "subunits": 5110},
  PT: {"name": "Portugal", "currency": "EUR", "units": 11.44, "decimals": 2, "subunits": 1144},
  PY: {"name": "Paraguay", "currency": "PYG", "units": 63032, "decimals": 0, "subunits": 63032},
  QA: {"name": "Qatar", "currency": "QAR", "units": 36.4, "decimals": 2, "subunits": 3640},
  RO: {"name": "Romania", "currency": "RON", "units": 60.17, "decimals": 2, "subunits": 6017},
  RS: {"name": "Serbia", "currency": "RSD", "units": 1313, "decimals": 0, "subunits": 131300},
  RU: {"name": "Russia", "currency": "RUB", "units": 832, "decimals": 0, "subunits": 83200},
  SA: {"name": "Saudi Arabia", "currency": "SAR", "units": 43.13, "decimals": 2, "subunits": 4313},
  SE: {"name": "Sweden", "currency": "SEK", "units": 131.58, "decimals": 2, "subunits": 13158},
  SG: {"name": "Singapore", "currency": "SGD", "units": 14.16, "decimals": 2, "subunits": 1416},
  SI: {"name": "Slovenia", "currency": "EUR", "units": 11.34, "decimals": 2, "subunits": 1134},
  SK: {"name": "Slovakia", "currency": "EUR", "units": 11.44, "decimals": 2, "subunits": 1144},
  SM: {"name": "San Marino", "currency": "EUR", "units": 9.3, "decimals": 2, "subunits": 930},
  SN: {"name": "Senegal", "currency": "XOF", "units": 7198, "decimals": 0, "subunits": 7198},
  SV: {"name": "El Salvador", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  TC: {"name": "Turks & Caicos Islands", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  TH: {"name": "Thailand", "currency": "THB", "units": 364.47, "decimals": 2, "subunits": 36447},
  TR: {"name": "Türkiye", "currency": "TRY", "units": 614.86, "decimals": 2, "subunits": 61486},
  TW: {"name": "Taiwan", "currency": "TWD", "units": 347.34, "decimals": 2, "subunits": 34734},
  TZ: {"name": "Tanzania", "currency": "TZS", "units": 26883, "decimals": 0, "subunits": 2688300},
  UA: {"name": "Ukraine", "currency": "UAH", "units": 544.26, "decimals": 2, "subunits": 54426},
  US: {"name": "United States", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  UZ: {"name": "Uzbekistan", "currency": "UZS", "units": 137061, "decimals": 0, "subunits": 13706100},
  VA: {"name": "Vatican City", "currency": "EUR", "units": 9.3, "decimals": 2, "subunits": 930},
  VG: {"name": "British Virgin Islands", "currency": "USD", "units": 10.0, "decimals": 2, "subunits": 1000},
  VN: {"name": "Vietnam", "currency": "VND", "units": 260052, "decimals": 0, "subunits": 260052},
  ZA: {"name": "South Africa", "currency": "ZAR", "units": 202.54, "decimals": 2, "subunits": 20254}
})

/** Upper-case, two-letter country code, or null when the value is not one. */
export function normaliseCountryCode(value) {
  const code = String(value ?? '').trim().toUpperCase()
  return /^[A-Z]{2}$/.test(code) ? code : null
}

/**
 * The price entry for a country. Unknown countries (or none given) fall back to
 * the base USD entry; the caller decides whether a missing country means "home"
 * (India) or "unknown", so both cases are expressible.
 */
export function priceForCountry(country) {
  const code = normaliseCountryCode(country)
  if (code && COUNTRY_PRICING[code]) return COUNTRY_PRICING[code]
  return COUNTRY_PRICING[BASE_COUNTRY]
}

/**
 * The Razorpay plan slug for a price entry. The US USD 10.00 plan keeps the
 * established 'yearly_usd' slug (it is already provisioned and cached); every
 * other price gets 'yearly_<currency>_<subunits>'. Slugs are plain strings stored
 * on subscription rows, so they must be stable.
 */
export function planSlugForPrice(entry) {
  const currency = String(entry.currency || '').toUpperCase()
  const subunits = Number(entry.subunits) || 0
  if (currency === 'USD' && subunits === 1000) return 'yearly_usd'
  // India at INR 120 keeps the long-standing 'yearly' slug, which maps to the
  // RAZORPAY_PLAN_YEARLY plan that already exists (no duplicate INR plan).
  if (currency === 'INR' && subunits === 12000) return 'yearly'
  return `yearly_${currency.toLowerCase()}_${subunits}`
}

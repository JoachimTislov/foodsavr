// Sample data shared by screens. Plain data only; screens pass it to
// components. "Today" in every design is Monday 30 November 2026.

export const products = [
  { name: 'TINE Lettmelk 1 l', meta: '1 pc · bought Thu', glyph: 'local_drink', days: 0, location: 'Fridge' },
  { name: 'Kjøttdeig 400 g', meta: '1 pack · bought Thu', glyph: 'set_meal', days: 1, location: 'Fridge' },
  { name: 'Grovbrød', meta: '1 loaf', glyph: 'bakery_dining', days: 2, location: 'Pantry' },
  { name: 'Kyllingfilet 400 g', meta: '1 pack', glyph: 'set_meal', days: -1, location: 'Fridge' },
  { name: 'Jarlsberg 700 g', meta: '1 pc', glyph: 'egg_alt', days: 14, location: 'Fridge' },
  { name: 'Frosne erter 750 g', meta: '1 bag', glyph: 'ac_unit', days: 92, location: 'Freezer' },
  { name: 'Havregryn 1 kg', meta: '1 bag', glyph: 'rice_bowl', days: null, location: 'Pantry' },
];

export const expiring = products.filter((p) => p.days !== null && p.days <= 3);

// Personal catalog (#1241): the owner's base products as listed on the
// Products tab. Identity facts only — never an expiry date; `stockUnits` is a
// read-only summary projected from inventory, and zero-stock products list too.
export const personalCatalog = [
  { name: 'TINE Lettmelk 1 l', brand: 'TINE', category: 'Dairy', barcode: '7038010000134', glyph: 'local_drink', stockUnits: 1 },
  { name: 'Jarlsberg 700 g', brand: 'Jarlsberg', category: 'Dairy', barcode: '7038010009567', glyph: 'egg_alt', stockUnits: 2 },
  { name: 'Grovbrød', brand: 'Gilde', category: 'Bakery', barcode: '7039207001234', glyph: 'bakery_dining', stockUnits: 1 },
  { name: 'Kaffe Filterm. 250 g', brand: 'Rema 1000', category: 'Pantry', barcode: '7035120001234', glyph: 'coffee', stockUnits: 0 },
  { name: 'Havregryn 1 kg', brand: 'Kornmo', category: 'Pantry', barcode: '7039528000123', glyph: 'rice_bowl', stockUnits: 1 },
  { name: 'Frosne erter 750 g', brand: 'Findus', category: 'Frozen', barcode: '7038610001234', glyph: 'ac_unit', stockUnits: 3 },
];

export const insights = {
  tracked: 24,
  expiring: 3,
  expired: 1,
  shopping: 5,
  receipts: 4,
};

export const shoppingList = {
  name: 'Helg',
  items: [
    { name: 'Egg', quantity: '12 pc' },
    { name: 'Bananer', quantity: '6 pc' },
    { name: 'Kaffe', quantity: '1 pack' },
  ],
};

// Suggested shopping (#195, #338): every suggestion carries its reason.
export const suggestions = [
  { id: 'milk', name: 'Lettmelk', quantity: '2 l', reason: 'Usually every 5 days; last bought 6 days ago', reasonIcon: 'history' },
  { id: 'butter', name: 'Smør', quantity: '1 pc', reason: 'Ran out on Saturday', reasonIcon: 'trending_down' },
  { id: 'tortilla', name: 'Tortilla', quantity: '8 pc', reason: 'Missing for Taco Friday', reasonIcon: 'restaurant_menu' },
  { id: 'chicken', name: 'Kyllingfilet', quantity: '400 g', reason: 'Expired yesterday; you buy it weekly', reasonIcon: 'error_outline' },
];

export const why = {
  milk: {
    title: 'Why Lettmelk?',
    facts: [
      { label: 'Bought', value: '6 times in 30 days' },
      { label: 'Usually lasts', value: '5 days' },
      { label: 'Last bought', value: 'Tue 24 Nov (6 days ago)' },
      { label: 'In stock now', value: '1 l, expires today' },
    ],
    source: 'From your receipts and Rema 1000 purchases',
  },
};

// Receipt review (#193): raw line, matched product, confidence.
export const receipt = {
  store: 'Rema 1000 Lade',
  date: 'Mon 30 Nov, 17:42',
  lines: [
    { status: 'check', raw: 'GRØNNS.MIX 450G', name: 'Grønnsaksblanding', quantity: '450 g', why: '3 possible products', location: 'Freezer', fixAction: 'fix-veg', skipAction: 'skip-veg' },
    { status: 'check', raw: 'KYLL.FILET STRIM', name: 'Kyllingfilet strimler', quantity: '400 g', why: 'weight unclear', location: 'Fridge', fixAction: 'fix-chicken', skipAction: 'skip-chicken' },
    { status: 'ready', raw: 'TINE LETTMELK 1L', name: 'TINE Lettmelk', quantity: '1 l', glyph: 'local_drink', location: 'Fridge', days: 7 },
    { status: 'ready', raw: 'EGG 12PK FRITTG', name: 'Egg frittgående', quantity: '12 pc', glyph: 'egg', location: 'Fridge', days: 21 },
    { status: 'ready', raw: 'JARLSBERG 700G', name: 'Jarlsberg', quantity: '700 g', glyph: 'egg_alt', location: 'Fridge', days: 30 },
    { status: 'ready', raw: 'BANAN', name: 'Bananer', quantity: '1.1 kg', glyph: 'eco', location: 'Pantry', days: 5 },
    { status: 'ready', raw: 'GROVBRØD HJEMMEB', name: 'Grovbrød', quantity: '1 loaf', glyph: 'bakery_dining', location: 'Pantry', days: 4 },
    { status: 'ready', raw: 'KAFFE FILTERM.', name: 'Filterkaffe', quantity: '250 g', glyph: 'local_drink', location: 'Pantry', days: 180 },
    { status: 'ready', raw: 'TOMATER BEGER', name: 'Cherrytomater', quantity: '250 g', glyph: 'eco', location: 'Fridge', days: 6 },
    { status: 'ready', raw: 'RØMME LETT 3DL', name: 'Lettrømme', quantity: '3 dl', glyph: 'local_drink', location: 'Fridge', days: 12 },
    { status: 'ready', raw: 'ISBERGSALAT', name: 'Isbergsalat', quantity: '1 pc', glyph: 'eco', location: 'Fridge', days: 6 },
    { status: 'skipped', raw: 'PANT 3,00', name: 'Bottle deposit', quantity: '' },
  ],
  candidates: [
    { name: 'Frosne wokgrønnsaker', meta: 'Findus · 450 g', glyph: 'soup_kitchen' },
    { name: 'Grønnsaksblanding med mais', meta: 'Rema 1000 · 450 g', glyph: 'ac_unit' },
    { name: 'Suppegrønnsaker', meta: 'Coop · 450 g', glyph: 'soup_kitchen' },
  ],
};

// Meals (exploratory, #196).
export const week = [
  { dow: 'Mon', date: '30', today: true, meals: [{ slot: 'Dinner', title: 'Kyllingwok' }], use: ['Lettmelk (today)', 'Kjøttdeig (1 day)'] },
  { dow: 'Tue', date: '1', meals: [], use: ['Grovbrød (2 days)'] },
  { dow: 'Wed', date: '2', meals: [{ slot: 'Dinner', title: 'Fiskesuppe' }] },
  { dow: 'Thu', date: '3', meals: [] },
  { dow: 'Fri', date: '4', meals: [] },
  { dow: 'Sat', date: '5', meals: [{ slot: 'Lunch', title: 'Omelett med ost' }] },
  { dow: 'Sun', date: '6', meals: [] },
];

export const month = (() => {
  const cells = [];
  for (let d = 26; d <= 30; d++) cells.push({ date: String(d), out: true });
  const meals = { 2: ['Fiskesuppe'], 4: [], 5: ['Omelett med ost'], 9: ['Pasta pesto'], 11: ['Pizza'], 16: ['Linsesuppe'], 18: ['Taco'], 24: ['Ribbe', 'Risengrynsgrøt'], 25: ['Pinnekjøtt'] };
  for (let d = 1; d <= 31; d++) {
    cells.push({ date: String(d), meals: meals[d] ?? [], expiring: { 1: 1, 2: 1, 7: 2 }[d] });
  }
  cells.push({ date: '1', out: true }, { date: '2', out: true }, { date: '3', out: true });
  return cells;
})();

export const recipes = [
  { id: 'taco', title: 'Taco Friday', time: '30 min', servings: 4, glyph: 'kebab_dining', usesExpiring: 2, missing: 2 },
  { id: 'omelett', title: 'Omelett med ost', time: '15 min', servings: 2, glyph: 'egg', usesExpiring: 1, missing: 0 },
  { id: 'wok', title: 'Kyllingwok', time: '25 min', servings: 4, glyph: 'ramen_dining', missing: 0, planned: 'Mon' },
  { id: 'suppe', title: 'Fiskesuppe', time: '40 min', servings: 4, glyph: 'soup_kitchen', missing: 3, planned: 'Wed' },
  { id: 'pasta', title: 'Pasta pesto', time: '20 min', servings: 3, glyph: 'dinner_dining', missing: 1 },
];

export const taco = {
  title: 'Taco Friday',
  time: '30 min',
  servings: 4,
  ingredients: [
    { name: 'Kjøttdeig', amount: '400 g', status: 'have', days: 1, location: 'Fridge' },
    { name: 'Lettrømme', amount: '3 dl', status: 'have', days: 12, location: 'Fridge' },
    { name: 'Revet ost', amount: '200 g', status: 'partial', haveAmount: '100 g', days: 9, location: 'Fridge' },
    { name: 'Isbergsalat', amount: '1 pc', status: 'have', days: 3, location: 'Fridge' },
    { name: 'Tortilla', amount: '8 pc', status: 'missing' },
    { name: 'Tacokrydder', amount: '1 bag', status: 'missing' },
  ],
  steps: [
    'Brown the mince in a hot pan, about 5 minutes.',
    'Add the spice mix and 1 dl water; simmer for 5 minutes.',
    'Chop the lettuce; warm the tortillas.',
    'Serve with sour cream and grated cheese.',
  ],
};

const fs = require('fs');
const path = require('path');
const {
  assertSucceeds,
  assertFails,
  initializeTestEnvironment,
} = require('@firebase/rules-unit-testing');
const firebase = require('firebase/compat/app');
require('firebase/compat/firestore');

const { FieldValue, Timestamp } = firebase.firestore;

const PROJECT_ID = 'demo-rules-test';
const ALICE = 'alice';
const BOB = 'bob';
const ADMIN = 'admin-user';

function rulesPath() {
  const override = process.env.FIRESTORE_RULES_PATH;
  if (override) return override;
  return path.join(__dirname, '..', '..', 'firestore.rules');
}

// FIRESTORE_EMULATOR_HOST is host:port, as set by the Firebase CLI.
// The default matches the emulator port the app and the CI action use
// (lib/utils/config.dart, .github/actions/start-firebase-emulators/action.yml);
// test/constants/emulator_ports_test.dart fails when they drift apart.
function emulatorAddress() {
  const [host, port] = (process.env.FIRESTORE_EMULATOR_HOST || 'localhost:8737').split(':');
  return { host, port: Number(port) };
}

let testEnv;

beforeAll(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: fs.readFileSync(rulesPath(), 'utf8'),
      ...emulatorAddress(),
    },
  });
});

beforeEach(async () => {
  await testEnv.clearFirestore();
});

afterAll(async () => {
  if (testEnv) await testEnv.cleanup();
});

function aliceDb() {
  return testEnv.authenticatedContext(ALICE).firestore();
}

function bobDb() {
  return testEnv.authenticatedContext(BOB).firestore();
}

function adminDb() {
  return testEnv.authenticatedContext(ADMIN).firestore();
}

function unauthDb() {
  return testEnv.unauthenticatedContext().firestore();
}

function seedAdmin() {
  return seedDoc('roles/admins', { [ADMIN]: true });
}

async function seedDoc(docPath, data) {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(docPath).set(data);
  });
}

async function readDoc(docPath) {
  let data;
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    data = (await ctx.firestore().doc(docPath).get()).data();
  });
  return data;
}

function seedProduct(id, data) {
  return seedDoc(`products/${id}`, data);
}

function ownedCollection(userId, id, extra = {}) {
  return { id, name: 'Pantry', userId, productIds: [], type: 'inventory', ...extra };
}

function ownedProduct(userId, extra = {}) {
  return {
    name: 'Test Product',
    userId,
    isGlobal: false,
    productIds: [],
    ...extra,
  };
}

describe('products', () => {
  test('owner can read, write and delete their own product', async () => {
    const db = aliceDb();
    await assertSucceeds(db.collection('products').doc('p1').set(ownedProduct(ALICE)));
    await assertSucceeds(db.collection('products').doc('p1').get());
    await assertSucceeds(
      db.collection('products').doc('p1').update({ name: 'Renamed' }),
    );
    await assertSucceeds(db.collection('products').doc('p1').delete());
  });

  test('non-owner cannot read or write a personal product', async () => {
    await seedProduct('p2', ownedProduct(ALICE));
    const db = bobDb();
    await assertFails(db.collection('products').doc('p2').get());
    await assertFails(
      db.collection('products').doc('p2').update({ name: 'Hacked' }),
    );
    await assertFails(db.collection('products').doc('p2').delete());
  });

  test('a user cannot create a product owned by someone else', async () => {
    const db = bobDb();
    await assertFails(db.collection('products').doc('p3').set(ownedProduct(ALICE)));
  });

  test('a non-admin cannot create or set isGlobal on a product', async () => {
    const db = aliceDb();
    await assertFails(
      db.collection('products').doc('p6').set(ownedProduct(ALICE, { isGlobal: true })),
    );
    await seedProduct('p7', ownedProduct(ALICE));
    await assertFails(
      db.collection('products').doc('p7').update({ isGlobal: true }),
    );
  });

  test('an owner cannot re-assign userId on update', async () => {
    await seedProduct('p8', ownedProduct(ALICE));
    const db = aliceDb();
    await assertFails(
      db.collection('products').doc('p8').update({ userId: BOB }),
    );
  });

  test('signed-in users can read global products', async () => {
    await seedProduct('p4', ownedProduct('global', { isGlobal: true }));
    await assertSucceeds(bobDb().collection('products').doc('p4').get());
  });

  // #1204: the #866 migration published the global catalog as
  // userId 'global' documents; any such doc left without isGlobal == true
  // must still be readable by get, or getProductById cannot open it.
  test('signed-in users can read a global-owner product without isGlobal (#1204)', async () => {
    await seedProduct('g-legacy', ownedProduct('global', { isGlobal: false }));
    await seedProduct('g-no-flag', { name: 'No flag', userId: 'global' });
    await assertSucceeds(bobDb().collection('products').doc('g-legacy').get());
    await assertSucceeds(bobDb().collection('products').doc('g-no-flag').get());
  });

  test('unauthenticated users cannot read a global-owner product (#1204)', async () => {
    await seedProduct('g-legacy', ownedProduct('global', { isGlobal: false }));
    await assertFails(unauthDb().collection('products').doc('g-legacy').get());
  });

  test('a global-owner product cannot be written by a non-admin (#1204)', async () => {
    await seedProduct('g-legacy', ownedProduct('global', { isGlobal: false }));
    const db = bobDb();
    await assertFails(db.collection('products').doc('g-legacy').update({ name: 'Hacked' }));
    await assertFails(db.collection('products').doc('g-legacy').delete());
    await assertFails(db.collection('products').doc('g-new').set(ownedProduct('global')));
  });

  test('a global-owner product list query succeeds for signed-in users (#1204)', async () => {
    await seedProduct('g1', ownedProduct('global', { isGlobal: true }));
    await seedProduct('g2', ownedProduct('global', { isGlobal: false }));
    await seedProduct('mine', ownedProduct(BOB));
    await assertSucceeds(
      bobDb().collection('products').where('userId', '==', 'global').get(),
    );
  });

  test('unauthenticated access is denied', async () => {
    await seedProduct('p5', ownedProduct(ALICE));
    const db = unauthDb();
    await assertFails(db.collection('products').doc('p5').get());
    await assertFails(db.collection('products').doc('p5').set(ownedProduct(BOB)));
  });
});

describe('products: admin', () => {
  beforeEach(seedAdmin);

  test('admin can create, update and delete a global product', async () => {
    const db = adminDb();
    const global = ownedProduct('global', { isGlobal: true });
    await assertSucceeds(db.collection('products').doc('g1').set(global));
    await assertSucceeds(
      db.collection('products').doc('g1').update({ name: 'Renamed' }),
    );
    await assertSucceeds(db.collection('products').doc('g1').delete());
  });

  test('admin cannot write another user\'s personal product', async () => {
    await seedProduct('p1', ownedProduct(ALICE));
    const db = adminDb();
    await assertFails(db.collection('products').doc('p1').get());
    await assertFails(db.collection('products').doc('p1').update({ name: 'x' }));
    await assertFails(db.collection('products').doc('p1').delete());
  });

  test('admin cannot set a non-global userId on a global product', async () => {
    await seedProduct('g2', ownedProduct('global', { isGlobal: true }));
    const db = adminDb();
    await assertFails(
      db.collection('products').doc('g3').set(ownedProduct(ADMIN, { isGlobal: true })),
    );
    await assertFails(
      db.collection('products').doc('g2').update({ userId: ADMIN }),
    );
  });
});

describe('collections', () => {
  test('owner can read and write their collection', async () => {
    const db = aliceDb();
    await assertSucceeds(
      db.collection('collections').doc('c1').set({
        id: 'c1',
        name: 'Pantry',
        userId: ALICE,
        productIds: [],
        type: 'inventory',
      }),
    );
    await assertSucceeds(db.collection('collections').doc('c1').get());
    await assertSucceeds(db.collection('collections').doc('c1').delete());
  });

  test('another user cannot read or write it', async () => {
    await seedDoc('collections/c2', ownedCollection(BOB, 'c2', { name: 'Bob Pantry' }));
    const db = aliceDb();
    await assertFails(db.collection('collections').doc('c2').get());
    await assertFails(
      db.collection('collections').doc('c2').update({ name: 'Stolen' }),
    );
  });

  test('an owner cannot re-assign userId on update', async () => {
    const db = aliceDb();
    await assertSucceeds(
      db.collection('collections').doc('c3').set(ownedCollection(ALICE, 'c3')),
    );
    await assertFails(
      db.collection('collections').doc('c3').update({ userId: BOB }),
    );
  });
});

describe('roles', () => {
  test('non-admins cannot read or write the admin registry', async () => {
    await seedAdmin();
    const db = aliceDb();
    await assertFails(db.collection('roles').doc('admins').get());
    await assertFails(db.collection('roles').doc('admins').set({ [ALICE]: true }));
  });

  test('admins can read but not write the admin registry', async () => {
    await seedAdmin();
    await assertSucceeds(adminDb().collection('roles').doc('admins').get());
    await assertFails(
      adminDb().collection('roles').doc('admins').update({ [BOB]: true }),
    );
  });
});

describe('queries used by the app', () => {
  beforeEach(async () => {
    await seedAdmin();
    await seedProduct('g1', ownedProduct('global', { isGlobal: true }));
    await seedProduct('a1', ownedProduct(ALICE, { registryType: 'current' }));
    await seedProduct('a2', ownedProduct(ALICE, { registryType: 'personal' }));
    await seedProduct('b1', ownedProduct(BOB, { registryType: 'current' }));
    await seedDoc('collections/ca', ownedCollection(ALICE, 'ca', { productIds: ['a1'] }));
    await seedDoc('collections/cb', ownedCollection(BOB, 'cb'));
  });

  test('own, personal, global and collection queries succeed', async () => {
    const db = aliceDb();
    const products = db.collection('products');
    await assertSucceeds(
      products.where('userId', '==', ALICE).where('isGlobal', '==', false).get(),
    );
    await assertSucceeds(
      products.where('userId', '==', ALICE).where('registryType', '==', 'personal').get(),
    );
    await assertSucceeds(products.where('isGlobal', '==', true).get());
    await assertSucceeds(db.collection('collections').where('userId', '==', ALICE).get());
  });

  test('unfiltered and foreign queries are denied', async () => {
    const db = aliceDb();
    await assertFails(db.collection('products').get());
    await assertFails(db.collection('collections').get());
    await assertFails(db.collection('products').where('userId', '==', BOB).get());
    await assertFails(db.collection('collections').where('userId', '==', BOB).get());
  });

  test('anonymous-user cleanup: query and batch delete own documents', async () => {
    const db = aliceDb();
    const snap = await assertSucceeds(
      db.collection('products').where('userId', '==', ALICE).get(),
    );
    const batch = db.batch();
    snap.docs.forEach((d) => batch.delete(d.ref));
    await assertSucceeds(batch.commit());
  });
});

describe('collections write patterns', () => {
  beforeEach(() => seedDoc('collections/ca', ownedCollection(ALICE, 'ca')));

  test('arrayUnion and arrayRemove by the owner succeed; foreign denied', async () => {
    const ref = aliceDb().doc('collections/ca');
    await assertSucceeds(ref.update({ productIds: FieldValue.arrayUnion('p9') }));
    await assertSucceeds(ref.update({ productIds: FieldValue.arrayRemove('p9') }));
    await assertFails(
      bobDb().doc('collections/ca').update({ productIds: FieldValue.arrayUnion('x') }),
    );
  });

  test('batch create of own collections succeeds; a foreign one is denied', async () => {
    const db = aliceDb();
    const batch = db.batch();
    batch.set(db.doc('collections/n1'), ownedCollection(ALICE, 'n1'));
    batch.set(db.doc('collections/n2'), ownedCollection(ALICE, 'n2', { type: 'shopping' }));
    await assertSucceeds(batch.commit());
    await assertFails(db.doc('collections/n3').set(ownedCollection(BOB, 'n3')));
  });
});

describe('collections: membershipRevision', () => {
  test('a new collection starts at 0 or 1, or without the field', async () => {
    const db = aliceDb();
    await assertSucceeds(db.doc('collections/r0').set(ownedCollection(ALICE, 'r0')));
    await assertSucceeds(
      db.doc('collections/r1').set(ownedCollection(ALICE, 'r1', { membershipRevision: 0 })),
    );
    await assertSucceeds(
      db.doc('collections/r2').set({
        ...ownedCollection(ALICE, 'r2', { productIds: ['p1'] }),
        membershipRevision: FieldValue.increment(1),
      }),
    );
  });

  test('a new collection cannot start at an arbitrary revision', async () => {
    const db = aliceDb();
    for (const value of [2, -1, 'one', 1.5]) {
      await assertFails(
        db.doc('collections/rx').set(ownedCollection(ALICE, 'rx', { membershipRevision: value })),
      );
    }
  });

  test('a membership write may increment it by one', async () => {
    await seedDoc('collections/ca', ownedCollection(ALICE, 'ca', { membershipRevision: 3 }));
    const ref = aliceDb().doc('collections/ca');
    await assertSucceeds(
      ref.update({
        productIds: FieldValue.arrayUnion('p1'),
        membershipRevision: FieldValue.increment(1),
      }),
    );
    // Read-repair writes the revision it read plus one.
    await assertSucceeds(
      ref.update({ productIds: FieldValue.arrayRemove('p1'), membershipRevision: 5 }),
    );
    // A metadata edit leaves it unchanged.
    await assertSucceeds(ref.update({ name: 'Renamed' }));
  });

  test('a collection without the field reads as revision 0', async () => {
    await seedDoc('collections/ca', ownedCollection(ALICE, 'ca'));
    const ref = aliceDb().doc('collections/ca');
    await assertFails(ref.update({ membershipRevision: 2 }));
    await assertSucceeds(
      ref.update({
        productIds: FieldValue.arrayUnion('p1'),
        membershipRevision: FieldValue.increment(1),
      }),
    );
  });

  test('a decrement, a jump, a removal or a non-integer is denied', async () => {
    await seedDoc('collections/ca', ownedCollection(ALICE, 'ca', { membershipRevision: 3 }));
    const ref = aliceDb().doc('collections/ca');
    for (const value of [2, 0, 5, 100, 'four', 3.5, null]) {
      await assertFails(ref.update({ membershipRevision: value }));
    }
    await assertFails(ref.update({ membershipRevision: FieldValue.increment(2) }));
    await assertFails(ref.update({ membershipRevision: FieldValue.increment(-1) }));
    await assertFails(ref.update({ membershipRevision: FieldValue.delete() }));
    // A full overwrite that drops the field resets it to 0.
    await assertFails(ref.set(ownedCollection(ALICE, 'ca')));
  });
});

// The batch shapes BulkItemsRepository commits (#691): one update per
// collection per batch, with a single increment when its members change.
describe('collections: bulk membership batches', () => {
  async function seedBulk() {
    await seedDoc('collections/fridge', ownedCollection(ALICE, 'fridge', {
      productIds: ['p1', 'p2'],
      membershipRevision: 3,
    }));
    await seedDoc('collections/shop', ownedCollection(ALICE, 'shop', {
      type: 'shoppingList',
      productIds: ['p1'],
      textItems: { t1: { name: 'Milk' } },
    }));
    for (const id of ['p1', 'p2']) {
      await seedProduct(id, ownedProduct(ALICE, { name: id }));
    }
  }

  test('a delete removing members from several collections commits', async () => {
    await seedBulk();
    const db = aliceDb();
    const batch = db.batch();
    batch.update(db.doc('collections/fridge'), {
      productIds: FieldValue.arrayRemove('p1', 'p2'),
      membershipRevision: FieldValue.increment(1),
    });
    batch.update(db.doc('collections/shop'), {
      productIds: FieldValue.arrayRemove('p1'),
      membershipRevision: FieldValue.increment(1),
      'textItems.t1': FieldValue.delete(),
    });
    batch.delete(db.doc('products/p1'));
    batch.delete(db.doc('products/p2'));
    await assertSucceeds(batch.commit());

    const fridge = await readDoc('collections/fridge');
    expect(fridge.membershipRevision).toBe(4);
    expect(fridge.productIds).toEqual([]);
  });

  test('a move adding and removing members commits', async () => {
    await seedBulk();
    await seedDoc('collections/pantry', ownedCollection(ALICE, 'pantry'));
    const db = aliceDb();
    const batch = db.batch();
    batch.update(db.doc('collections/pantry'), {
      productIds: FieldValue.arrayUnion('p1', 'p2'),
      membershipRevision: FieldValue.increment(1),
    });
    batch.update(db.doc('collections/fridge'), {
      productIds: FieldValue.arrayRemove('p1', 'p2'),
      membershipRevision: FieldValue.increment(1),
    });
    await assertSucceeds(batch.commit());

    const pantry = await readDoc('collections/pantry');
    const fridge = await readDoc('collections/fridge');
    expect(pantry.productIds).toEqual(['p1', 'p2']);
    expect(pantry.membershipRevision).toBe(1);
    expect(fridge.productIds).toEqual([]);
    expect(fridge.membershipRevision).toBe(4);
  });

  test('two increments of one collection in a batch are denied', async () => {
    await seedBulk();
    const db = aliceDb();
    const batch = db.batch();
    batch.update(db.doc('collections/fridge'), {
      productIds: FieldValue.arrayRemove('p1'),
      membershipRevision: FieldValue.increment(1),
    });
    batch.update(db.doc('collections/fridge'), {
      productIds: FieldValue.arrayRemove('p2'),
      membershipRevision: FieldValue.increment(1),
    });
    await assertFails(batch.commit());

    // Control: the same two updates with a single increment commit, so the
    // second increment is what the rules deny.
    const control = db.batch();
    control.update(db.doc('collections/fridge'), {
      productIds: FieldValue.arrayRemove('p1'),
      membershipRevision: FieldValue.increment(1),
    });
    control.update(db.doc('collections/fridge'), {
      productIds: FieldValue.arrayRemove('p2'),
    });
    await assertSucceeds(control.commit());
  });
});

describe('products: app write shapes', () => {
  test('full toJson-style update and personal registry create by the owner', async () => {
    await seedProduct('a1', ownedProduct(ALICE, { registryType: 'current' }));
    const db = aliceDb();
    await assertSucceeds(
      db.doc('products/a1').update({
        id: 'a1',
        name: 'A2',
        description: 'd',
        userId: ALICE,
        isGlobal: false,
        registryType: 'current',
        expiries: [],
        nonExpiringQuantity: 1,
        tags: [],
      }),
    );
    await assertSucceeds(
      db.doc('products/n1').set(
        ownedProduct(ALICE, { id: 'n1', registryType: 'personal', tags: [] }),
      ),
    );
  });

  test('cannot edit a global product, self-escalate or use an unknown registryType', async () => {
    await seedProduct('g1', ownedProduct('global', { isGlobal: true }));
    await seedProduct('a1', ownedProduct(ALICE, { registryType: 'current' }));
    const db = aliceDb();
    await assertFails(db.doc('products/g1').update({ name: 'x' }));
    await assertFails(db.doc('products/g1').delete());
    await assertFails(db.doc('products/n2').set(ownedProduct('global', { isGlobal: true })));
    await assertFails(db.doc('products/a1').update({ registryType: 'bogus' }));
  });
});

describe('users/{uid}/**', () => {
  test('owner reads and merge-writes preferences; others denied', async () => {
    const prefs = 'users/alice/settings/preferences';
    await assertSucceeds(aliceDb().doc(prefs).set({ expiringSoonDays: 5 }, { merge: true }));
    await assertSucceeds(aliceDb().doc(prefs).get());
    await assertFails(bobDb().doc(prefs).get());
    await assertFails(bobDb().doc(prefs).set({ x: 1 }));
    await assertFails(bobDb().doc('users/alice').get());
    await assertFails(unauthDb().doc(prefs).get());
  });
});

describe('owners/{uid}/rawEvents', () => {
  function rawEvent(id, ownerId, extra = {}) {
    return {
      id,
      ownerId,
      source: 'receipt',
      provider: 'rema',
      externalId: 'abc',
      occurredAt: Timestamp.now(),
      receivedAt: FieldValue.serverTimestamp(),
      payload: { store: 'Rema', productIds: ['1'] },
      schemaVersion: 1,
      ...extra,
    };
  }

  test('owner creates and reads once; update, overwrite and foreign access denied', async () => {
    const id = 'receipt:rema:abc';
    const ref = aliceDb().doc(`owners/${ALICE}/rawEvents/${id}`);
    await assertSucceeds(ref.set(rawEvent(id, ALICE)));
    await assertSucceeds(ref.get());
    await assertFails(ref.set(rawEvent(id, ALICE)));
    await assertFails(ref.update({ payload: {} }));
    await assertFails(bobDb().doc(`owners/${ALICE}/rawEvents/${id}`).get());
    await assertFails(bobDb().doc(`owners/${ALICE}/rawEvents/x`).set(rawEvent('x', ALICE)));
  });

  test('a personal owner erases their own event; update stays impossible', async () => {
    const id = 'receipt:rema:del';
    const ref = aliceDb().doc(`owners/${ALICE}/rawEvents/${id}`);
    await assertSucceeds(ref.set(rawEvent(id, ALICE)));
    await assertFails(bobDb().doc(`owners/${ALICE}/rawEvents/${id}`).delete());
    await assertSucceeds(ref.delete());
    // The inbox is create-only: the same id can be created again.
    await assertSucceeds(ref.set(rawEvent(id, ALICE)));
    await assertFails(ref.update({ payload: {} }));
  });

  test('owner lists their own receipts; others cannot list them', async () => {
    const id = 'receipt:rema:def';
    await assertSucceeds(aliceDb().doc(`owners/${ALICE}/rawEvents/${id}`).set(rawEvent(id, ALICE)));
    const receipts = aliceDb()
      .collection(`owners/${ALICE}/rawEvents`)
      .where('source', '==', 'receipt');
    await assertSucceeds(receipts.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/rawEvents`).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/rawEvents`).get());
  });

  test('malformed events are denied', async () => {
    const db = aliceDb();
    const ref = db.doc(`owners/${ALICE}/rawEvents/y`);
    await assertFails(ref.set(rawEvent('other', ALICE)));
    await assertFails(ref.set(rawEvent('y', BOB)));
    await assertFails(ref.set(rawEvent('y', ALICE, { processedSeq: 3 })));
    await assertFails(ref.set(rawEvent('y', ALICE, { receivedAt: Timestamp.fromMillis(1) })));
    await assertFails(ref.set(rawEvent('y', ALICE, { extra: 1 })));
    await assertFails(ref.set(rawEvent('y', ALICE, { source: 'hack' })));
  });
});

describe('owners/{uid}/effects', () => {
  function effect(id, ownerId, extra = {}) {
    return {
      id,
      ownerId,
      operationId: `op-${id}`,
      kind: 'add',
      appliedAt: FieldValue.serverTimestamp(),
      quantity: 3,
      lines: [{ productId: 'p1', quantity: 3 }],
      ...extra,
    };
  }

  test('owner creates and reads; foreign access denied', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/effects/e1`);
    await assertSucceeds(ref.set(effect('e1', ALICE)));
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/effects`).get());
    await assertFails(bobDb().doc(`owners/${ALICE}/effects/e1`).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/effects`).get());
    await assertFails(unauthDb().doc(`owners/${ALICE}/effects/e1`).get());
  });

  test('malformed effects are denied', async () => {
    const db = aliceDb();
    const base = `owners/${ALICE}/effects`;
    await assertFails(db.doc(`${base}/x`).set(effect('other', ALICE)));
    await assertFails(db.doc(`${base}/x`).set(effect('x', BOB)));
    await assertFails(db.doc(`${base}/x`).set(effect('x', ALICE, { junk: 1 })));
    await assertFails(db.doc(`${base}/x`).set(effect('x', ALICE, { kind: 'hack' })));
    await assertFails(db.doc(`${base}/x`).set(
      effect('x', ALICE, { appliedAt: Timestamp.fromMillis(1) })));
    await assertFails(db.doc(`${base}/x`).set(
      effect('x', ALICE, { revertedAt: FieldValue.serverTimestamp() })));
    await assertFails(db.doc(`${base}/x`).set(
      effect('x', ALICE, { quantity: -1 })));
    await assertFails(db.doc(`${base}/x`).set(
      effect('x', ALICE, { quantity: 'three' })));
    await assertFails(bobDb().doc(`${base}/x`).set(effect('x', ALICE)));
  });

  test('the effect lines name the products it touched', async () => {
    const db = aliceDb();
    const base = `owners/${ALICE}/effects`;
    // A line is a product id and the quantity applied to it; an effect can
    // touch several products and count fractional quantities.
    await assertSucceeds(db.doc(`${base}/l1`).set(effect('l1', ALICE, {
      quantity: 5.5,
      lines: [
        { productId: 'p1', quantity: 4 },
        { productId: 'p2', quantity: 1.5 },
      ],
    })));
    // The lines are a list, capped in size, and part of the effect: an
    // effect without them is not one.
    const { lines, ...withoutLines } = effect('l2', ALICE);
    await assertFails(db.doc(`${base}/l2`).set(withoutLines));
    await assertFails(db.doc(`${base}/l2`).set(effect('l2', ALICE, {
      lines: 'p1',
    })));
    await assertFails(db.doc(`${base}/l2`).set(effect('l2', ALICE, {
      lines: Array.from({ length: 101 }, () => ({ productId: 'p1', quantity: 1 })),
    })));
  });

  test('an effect reverts once, and only by setting the revert fields', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/effects/e1`);
    await assertSucceeds(ref.set(effect('e1', ALICE)));
    // Core fields never change.
    await assertFails(ref.update({ quantity: 5 }));
    await assertFails(ref.update({ kind: 'consume' }));
    await assertFails(ref.update({ lines: [] }));
    // A revert sets revertedAt (and the shortfall when partial), once.
    await assertSucceeds(ref.update({
      revertedAt: FieldValue.serverTimestamp(),
      revertShortfall: 1,
    }));
    await assertFails(ref.update({ revertShortfall: 0 }));
    await assertFails(ref.update({ revertedAt: FieldValue.serverTimestamp() }));
    // Another user cannot touch the ledger.
    await assertFails(
      bobDb().doc(`owners/${ALICE}/effects/e2`).set(effect('e2', ALICE)));
    await assertFails(
      bobDb().doc(`owners/${ALICE}/effects/e1`).update({ revertShortfall: 0 }));
  });

  test('a personal owner erases their own effect; others cannot', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/effects/e1`);
    await assertSucceeds(ref.set(effect('e1', ALICE)));
    await assertFails(bobDb().doc(`owners/${ALICE}/effects/e1`).delete());
    await assertSucceeds(ref.delete());
  });
});

describe('owners/{uid}/inventory', () => {
  function inventoryEntry(id, ownerId, extra = {}) {
    return {
      id,
      ownerId,
      name: 'Milk',
      quantity: 2,
      schemaVersion: 1,
      ...extra,
    };
  }

  test('owner creates, reads, updates and deletes their entry', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/inventory/i1`);
    await assertSucceeds(ref.set(inventoryEntry('i1', ALICE)));
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/inventory`).get());
    await assertSucceeds(ref.set(inventoryEntry('i1', ALICE, { name: 'Oat milk' })));
    await assertSucceeds(ref.delete());
  });

  test('optional bounded fields are accepted', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/inventory/i2`);
    await assertSucceeds(ref.set(inventoryEntry('i2', ALICE, {
      catalogId: 'c1',
      barcode: '123',
      category: 'dairy',
      unit: 'liter',
      locationId: 'fridge',
      batches: [{ quantity: 1 }],
      expiryDate: '2026-01-01',
      notes: 'note',
      tags: ['dairy'],
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
      legacyProductId: 'p1',
    })));
  });

  test('an update cannot change id or ownerId', async () => {
    await seedDoc(`owners/${ALICE}/inventory/i3`, inventoryEntry('i3', ALICE));
    const ref = aliceDb().doc(`owners/${ALICE}/inventory/i3`);
    await assertFails(ref.set(inventoryEntry('other', ALICE)));
    await assertFails(ref.set(inventoryEntry('i3', BOB)));
  });

  test('foreign owners and unauthenticated users are denied', async () => {
    const path = `owners/${ALICE}/inventory/i4`;
    await assertFails(bobDb().doc(path).set(inventoryEntry('i4', ALICE)));
    await assertFails(bobDb().doc(path).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/inventory`).get());
    await assertFails(unauthDb().doc(path).get());
    await assertFails(unauthDb().doc(path).set(inventoryEntry('i4', ALICE)));
    await assertFails(
      aliceDb().doc(path).set(inventoryEntry('i4', BOB)));
  });

  test('malformed entries are denied', async () => {
    const db = aliceDb();
    const base = `owners/${ALICE}/inventory`;
    await assertFails(db.doc(`${base}/x`).set(inventoryEntry('other', ALICE)));
    await assertFails(db.doc(`${base}/x`).set(inventoryEntry('x', ALICE, { junk: 1 })));
    await assertFails(db.doc(`${base}/x`).set(inventoryEntry('x', ALICE, { name: 'n'.repeat(201) })));
    await assertFails(db.doc(`${base}/x`).set(inventoryEntry('x', ALICE, { quantity: -1 })));
    await assertFails(db.doc(`${base}/x`).set(inventoryEntry('x', ALICE, { quantity: 'two' })));
    await assertFails(db.doc(`${base}/x`).set(inventoryEntry('x', ALICE, { schemaVersion: 0 })));
    const { name, ...withoutName } = inventoryEntry('x', ALICE);
    await assertFails(db.doc(`${base}/x`).set(withoutName));
  });
});

describe('owners/{uid}/shopping', () => {
  function shoppingEntry(id, ownerId, extra = {}) {
    return {
      id,
      ownerId,
      listId: 'list-1',
      name: 'Bread',
      checked: false,
      quantity: 1,
      schemaVersion: 1,
      ...extra,
    };
  }

  test('owner creates, reads, updates and deletes their entry', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/shopping/s1`);
    await assertSucceeds(ref.set(shoppingEntry('s1', ALICE)));
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/shopping`).get());
    await assertSucceeds(
      ref.set(shoppingEntry('s1', ALICE, { checked: true, quantity: 2 })));
    await assertSucceeds(ref.delete());
  });

  test('optional bounded fields are accepted', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/shopping/s2`);
    await assertSucceeds(ref.set(shoppingEntry('s2', ALICE, {
      catalogId: 'c1',
      barcode: '123',
      category: 'bakery',
      unit: 'piece',
      notes: 'note',
      pendingOperationId: 'u:op-1',
      boughtAt: FieldValue.serverTimestamp(),
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
      legacyProductId: 'p1',
      legacyTextItemId: 't1',
    })));
  });

  test('an update cannot change id or ownerId', async () => {
    await seedDoc(`owners/${ALICE}/shopping/s3`, shoppingEntry('s3', ALICE));
    const ref = aliceDb().doc(`owners/${ALICE}/shopping/s3`);
    await assertFails(ref.set(shoppingEntry('other', ALICE)));
    await assertFails(ref.set(shoppingEntry('s3', BOB)));
  });

  test('foreign owners and unauthenticated users are denied', async () => {
    const path = `owners/${ALICE}/shopping/s4`;
    await assertFails(bobDb().doc(path).set(shoppingEntry('s4', ALICE)));
    await assertFails(bobDb().doc(path).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/shopping`).get());
    await assertFails(unauthDb().doc(path).get());
    await assertFails(unauthDb().doc(path).set(shoppingEntry('s4', ALICE)));
    await assertFails(aliceDb().doc(path).set(shoppingEntry('s4', BOB)));
  });

  test('malformed entries are denied', async () => {
    const db = aliceDb();
    const base = `owners/${ALICE}/shopping`;
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('other', ALICE)));
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('x', ALICE, { listId: '' })));
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('x', ALICE, {
      listId: 'l'.repeat(129),
    })));
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('x', ALICE, { name: 'n'.repeat(201) })));
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('x', ALICE, { checked: 'no' })));
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('x', ALICE, { quantity: 0 })));
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('x', ALICE, { quantity: 1.5 })));
    await assertFails(db.doc(`${base}/x`).set(shoppingEntry('x', ALICE, { junk: 1 })));
  });
});

describe('owners/{uid}/pending', () => {
  function pendingOperation(id, ownerId, extra = {}) {
    return {
      operationId: id,
      ownerId,
      listEntryId: 's1',
      kind: 'add',
      lines: [{ productId: 'p1', quantity: 1 }],
      createdAt: FieldValue.serverTimestamp(),
      schemaVersion: 1,
      ...extra,
    };
  }

  test('owner creates and reads; update is impossible; delete cancels', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/pending/u:op-1`);
    await assertSucceeds(ref.set(pendingOperation('u:op-1', ALICE)));
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/pending`).get());
    await assertFails(ref.update({ kind: 'remove' }));
    await assertFails(ref.set(pendingOperation('u:op-1', ALICE)));
    await assertSucceeds(ref.delete());
  });

  test('foreign owners and unauthenticated users are denied', async () => {
    const path = `owners/${ALICE}/pending/u:op-2`;
    await assertFails(bobDb().doc(path).set(pendingOperation('u:op-2', ALICE)));
    await assertFails(bobDb().doc(path).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/pending`).get());
    await assertFails(unauthDb().doc(path).get());
    await assertFails(unauthDb().doc(path).set(pendingOperation('u:op-2', ALICE)));
    await assertFails(aliceDb().doc(path).set(pendingOperation('u:op-2', BOB)));
    await assertFails(bobDb().doc(path).delete());
  });

  test('malformed operations are denied', async () => {
    const db = aliceDb();
    const base = `owners/${ALICE}/pending`;
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('other', ALICE)));
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('x', ALICE, { kind: 'remove' })));
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('x', ALICE, { lines: [] })));
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('x', ALICE, {
      lines: 'p1',
    })));
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('x', ALICE, {
      lines: Array.from({ length: 101 }, () => ({ productId: 'p1', quantity: 1 })),
    })));
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('x', ALICE, {
      createdAt: Timestamp.fromMillis(1),
    })));
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('x', ALICE, { junk: 1 })));
    await assertFails(db.doc(`${base}/x`).set(pendingOperation('x', ALICE, {
      listEntryId: '',
    })));
  });
});

describe('owners/{uid}/catalog', () => {
  function catalogEntry(id, ownerId, extra = {}) {
    return {
      id,
      ownerId,
      name: 'Milk',
      schemaVersion: 1,
      ...extra,
    };
  }

  test('owner creates, reads, updates and deletes their entry', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/catalog/c1`);
    await assertSucceeds(ref.set(catalogEntry('c1', ALICE)));
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/catalog`).get());
    await assertSucceeds(ref.set(catalogEntry('c1', ALICE, { name: 'Skimmed milk' })));
    await assertSucceeds(ref.delete());
  });

  test('optional bounded fields are accepted', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/catalog/c2`);
    await assertSucceeds(ref.set(catalogEntry('c2', ALICE, {
      barcode: '123',
      brand: 'Brand',
      category: 'dairy',
      defaultShelfLifeDays: 7,
      unit: 'liter',
      imageUrl: 'https://example.test/milk.png',
      source: 'barcode',
      notes: 'note',
      tags: ['dairy'],
      globalProductId: 'g1',
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
      legacyProductId: 'p1',
    })));
  });

  test('an update cannot change id or ownerId', async () => {
    await seedDoc(`owners/${ALICE}/catalog/c3`, catalogEntry('c3', ALICE));
    const ref = aliceDb().doc(`owners/${ALICE}/catalog/c3`);
    await assertFails(ref.set(catalogEntry('other', ALICE)));
    await assertFails(ref.set(catalogEntry('c3', BOB)));
  });

  test('foreign owners and unauthenticated users are denied', async () => {
    const path = `owners/${ALICE}/catalog/c4`;
    await assertFails(bobDb().doc(path).set(catalogEntry('c4', ALICE)));
    await assertFails(bobDb().doc(path).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/catalog`).get());
    await assertFails(unauthDb().doc(path).get());
    await assertFails(unauthDb().doc(path).set(catalogEntry('c4', ALICE)));
    await assertFails(aliceDb().doc(path).set(catalogEntry('c4', BOB)));
  });

  test('malformed entries are denied', async () => {
    const db = aliceDb();
    const base = `owners/${ALICE}/catalog`;
    await assertFails(db.doc(`${base}/x`).set(catalogEntry('other', ALICE)));
    await assertFails(db.doc(`${base}/x`).set(catalogEntry('x', ALICE, { junk: 1 })));
    await assertFails(db.doc(`${base}/x`).set(catalogEntry('x', ALICE, { name: 'n'.repeat(201) })));
    await assertFails(db.doc(`${base}/x`).set(catalogEntry('x', ALICE, { schemaVersion: 0 })));
    const { name, ...withoutName } = catalogEntry('x', ALICE);
    await assertFails(db.doc(`${base}/x`).set(withoutName));
  });
});

describe('owners/{uid}/catalogue (legacy path, #866)', () => {
  test('owner may read and delete but not create or update', async () => {
    await seedDoc(`owners/${ALICE}/catalogue/legacy1`, {
      id: 'legacy1',
      ownerId: ALICE,
      name: 'Legacy milk',
      schemaVersion: 1,
    });
    const ref = aliceDb().doc(`owners/${ALICE}/catalogue/legacy1`);
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/catalogue`).get());
    await assertFails(ref.set({
      id: 'legacy1',
      ownerId: ALICE,
      name: 'Changed',
      schemaVersion: 1,
    }));
    await assertFails(aliceDb().doc(`owners/${ALICE}/catalogue/new`).set({
      id: 'new',
      ownerId: ALICE,
      name: 'New',
      schemaVersion: 1,
    }));
    await assertSucceeds(ref.delete());
  });
});

describe('owners/{uid}/candidates', () => {
  function candidate(id, ownerId, extra = {}) {
    return {
      id,
      ownerId,
      name: 'Milk',
      schemaVersion: 1,
      status: 'pending',
      submittedAt: '2026-12-10T08:00:00.000Z',
      ...extra,
    };
  }

  test('owner creates and reads a pending candidate', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/candidates/c1`);
    await assertSucceeds(ref.set(candidate('c1', ALICE)));
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/candidates`).get());
  });

  test('owner cannot create an already-approved candidate', async () => {
    await assertFails(
      aliceDb().doc(`owners/${ALICE}/candidates/c1`).set(
        candidate('c1', ALICE, { status: 'approved' }),
      ),
    );
  });

  test('owner cannot review or write reviewedBy', async () => {
    await seedDoc(`owners/${ALICE}/candidates/c1`, candidate('c1', ALICE));
    await assertFails(
      aliceDb().doc(`owners/${ALICE}/candidates/c1`).set(
        candidate('c1', ALICE, { status: 'approved', reviewedBy: ALICE }),
      ),
    );
  });

  test('foreign owners cannot read another owner candidates', async () => {
    await seedDoc(`owners/${ALICE}/candidates/c1`, candidate('c1', ALICE));
    await assertFails(bobDb().doc(`owners/${ALICE}/candidates/c1`).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/candidates`).get());
  });

  test('admin lists the collection group and publishes', async () => {
    await seedAdmin();
    await seedDoc(`owners/${ALICE}/candidates/c1`, candidate('c1', ALICE));
    await assertSucceeds(adminDb().collectionGroup('candidates').get());
    await assertFails(aliceDb().collectionGroup('candidates').get());
    await assertSucceeds(
      adminDb().doc(`owners/${ALICE}/candidates/c1`).set(
        candidate('c1', ALICE, {
          status: 'approved',
          reviewedBy: ADMIN,
          reviewedAt: '2026-12-10T09:00:00.000Z',
        }),
      ),
    );
    await assertSucceeds(
      adminDb().collection('products').doc('c1').set(
        ownedProduct('global', { isGlobal: true, name: 'Milk' }),
      ),
    );
  });

  test('personal owner can delete a candidate for erasure', async () => {
    await seedDoc(`owners/${ALICE}/candidates/c1`, candidate('c1', ALICE));
    await assertSucceeds(aliceDb().doc(`owners/${ALICE}/candidates/c1`).delete());
  });
});

describe('owners/{uid}/history', () => {
  function historyEvent(eventId, ownerId, extra = {}) {
    return {
      eventId,
      ownerId,
      type: 'stock.added',
      schemaVersion: 1,
      occurredAt: new Date('2026-01-02T03:04:05.678Z').toISOString(),
      operationId: 'u:op-1',
      lines: [{ productId: 'p1', quantity: 1 }],
      ...extra,
    };
  }

  test('owner appends and reads; update is impossible', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/history/h1`);
    await assertSucceeds(ref.set(historyEvent('h1', ALICE)));
    await assertSucceeds(ref.get());
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/history`).get());
    await assertFails(ref.update({ type: 'stock.consumed' }));
    await assertFails(ref.set(historyEvent('h1', ALICE)));
  });

  test('a timestamp occurredAt and an optional recordedAt are accepted', async () => {
    const db = aliceDb();
    await assertSucceeds(db.doc(`owners/${ALICE}/history/h2`).set(
      historyEvent('h2', ALICE, { occurredAt: Timestamp.now() })));
    await assertSucceeds(db.doc(`owners/${ALICE}/history/h3`).set(
      historyEvent('h3', ALICE, { recordedAt: FieldValue.serverTimestamp() })));
  });

  test('a personal owner erases their own event; others cannot', async () => {
    const ref = aliceDb().doc(`owners/${ALICE}/history/h4`);
    await assertSucceeds(ref.set(historyEvent('h4', ALICE)));
    await assertFails(bobDb().doc(`owners/${ALICE}/history/h4`).delete());
    await assertSucceeds(ref.delete());
  });

  test('foreign owners and unauthenticated users are denied', async () => {
    const path = `owners/${ALICE}/history/h5`;
    await assertFails(bobDb().doc(path).set(historyEvent('h5', ALICE)));
    await assertFails(bobDb().doc(path).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/history`).get());
    await assertFails(unauthDb().doc(path).get());
    await assertFails(unauthDb().doc(path).set(historyEvent('h5', ALICE)));
    await assertFails(aliceDb().doc(path).set(historyEvent('h5', BOB)));
    await assertFails(unauthDb().doc(path).delete());
  });

  test('malformed events are denied', async () => {
    const db = aliceDb();
    const base = `owners/${ALICE}/history`;
    await assertFails(db.doc(`${base}/x`).set(historyEvent('other', ALICE)));
    await assertFails(db.doc(`${base}/x`).set(historyEvent('x', ALICE, { type: 'stock.exploded' })));
    await assertFails(db.doc(`${base}/x`).set(historyEvent('x', ALICE, { schemaVersion: 0 })));
    await assertFails(db.doc(`${base}/x`).set(historyEvent('x', ALICE, {
      occurredAt: 'o'.repeat(41),
    })));
    await assertFails(db.doc(`${base}/x`).set(historyEvent('x', ALICE, { occurredAt: 42 })));
    await assertFails(db.doc(`${base}/x`).set(historyEvent('x', ALICE, { junk: 1 })));
    const { type, ...withoutType } = historyEvent('x', ALICE);
    await assertFails(db.doc(`${base}/x`).set(withoutType));
    // Every published event shape fits the allowed key set.
    await assertSucceeds(db.doc(`${base}/k1`).set(historyEvent('k1', ALICE, {
      type: 'stock.effectReverted',
      effect: 'add',
      shortfall: 1,
    })));
    await assertSucceeds(db.doc(`${base}/k2`).set(historyEvent('k2', ALICE, {
      type: 'list.itemBought',
      listEntryId: 's1',
      line: { productId: 'p1', quantity: 1 },
    })));
    await assertSucceeds(db.doc(`${base}/k3`).set(historyEvent('k3', ALICE, {
      type: 'purchase.recorded',
      observation: { store: 'Rema' },
    })));
  });
});

describe('runtime_errors', () => {
  function runtimeError(extra = {}) {
    return {
      status: 'new',
      platform: 'web',
      environment: 'prod',
      deployment_level: 'firebase-spark',
      error_type: 'StateError',
      message: 'boom',
      reason: null,
      fatal: false,
      stack_frames: ['#0 a'],
      occurred_at: new Date().toISOString(),
      occurrence_count: 1,
      ...extra,
    };
  }

  test('signed-in create succeeds; read, update, delete and bad shapes are denied', async () => {
    const db = aliceDb();
    const errors = db.collection('runtime_errors');
    const ref = await assertSucceeds(errors.add(runtimeError()));
    await assertSucceeds(errors.add(runtimeError({ reason: 'r' })));
    await assertFails(db.doc(`runtime_errors/${ref.id}`).get());
    await assertFails(db.doc(`runtime_errors/${ref.id}`).update({ status: 'done' }));
    await assertFails(db.doc(`runtime_errors/${ref.id}`).delete());
    await assertFails(errors.get());
    await assertFails(errors.add(runtimeError({ message: 'x'.repeat(501) })));
    await assertFails(errors.add(runtimeError({ status: 'resolved' })));
    await assertFails(errors.add(runtimeError({ junk: 1 })));
    await assertFails(unauthDb().collection('runtime_errors').add(runtimeError()));
  });
});

describe('_migrations and unknown paths', () => {
  test('are denied, even for an admin', async () => {
    await seedAdmin();
    await assertFails(adminDb().doc('_migrations/m1').get());
    await assertFails(adminDb().doc('_migrations/m1').set({ a: 1 }));
    await assertFails(aliceDb().doc('whatever/x').get());
  });
});

describe('server-only BFF collections', () => {
  const BFF_COLLECTIONS = [
    'bff_tokens',
    'bff_rate_limits',
    'bff_blocks',
    'bff_enrichment_cache',
    'bff_tx_cache',
  ];

  test.each(BFF_COLLECTIONS)(
    '%s denies read, list, create, update, and delete for unauth, user, and admin',
    async (collectionName) => {
      await seedAdmin();
      await seedDoc(`${collectionName}/doc-1`, { uid: ALICE, marker: 'seeded' });

      for (const db of [unauthDb(), aliceDb(), adminDb()]) {
        await assertFails(db.doc(`${collectionName}/doc-1`).get());
        await assertFails(db.collection(collectionName).get());
        await assertFails(
          db.doc(`${collectionName}/doc-2`).set({ uid: ALICE, marker: 'new' }),
        );
        await assertFails(
          db.doc(`${collectionName}/doc-1`).update({ marker: 'tampered' }),
        );
        await assertFails(db.doc(`${collectionName}/doc-1`).delete());
      }
    },
  );
});

describe('Chunked >500-doc personal account erasure (ADR 0013 D7/B1)', () => {
  const OWNER_COLLECTIONS = [
    'inventory', 'effects', 'shopping', 'pending', 'catalog', 'candidates',
    'history', 'rawEvents',
  ];

  // Seeds ALICE's 667 documents (80 in each of her eight owner-scoped
  // collections, 20 products, 5 collections, her settings and user
  // document), a global product, BOB's history event, and a shared group's
  // history document, with security rules disabled.
  async function seedErasureFixture() {
    await testEnv.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      const writes = [];
      const add = (ref, data) => writes.push([ref, data]);
      for (const name of OWNER_COLLECTIONS) {
        const collection = db.collection(`owners/${ALICE}/${name}`);
        for (let i = 0; i < 80; i++) {
          add(collection.doc(`${name}-${i}`), { id: `${name}-${i}`, ownerId: ALICE });
        }
      }
      for (let i = 0; i < 20; i++) {
        add(db.doc(`products/alice-p-${i}`), ownedProduct(ALICE));
      }
      for (let i = 0; i < 5; i++) {
        add(db.doc(`collections/alice-c-${i}`), ownedCollection(ALICE, `alice-c-${i}`));
      }
      add(db.doc(`users/${ALICE}/settings/preferences`), { theme: 'dark' });
      add(db.doc(`users/${ALICE}`), { displayName: 'Alice' });
      add(db.doc('products/global-1'), { userId: 'global', isGlobal: true, name: 'Global' });
      add(db.doc(`owners/${BOB}/history/bob-1`), {
        eventId: 'bob-1', ownerId: BOB, type: 'stock.added',
        schemaVersion: 1, occurredAt: '2026-01-02T03:04:05.678Z',
      });
      add(db.doc('owners/group-1/history/group-1'), {
        eventId: 'group-1', ownerId: 'group-1', type: 'stock.added',
        schemaVersion: 1, occurredAt: '2026-01-02T03:04:05.678Z',
      });
      for (let start = 0; start < writes.length; start += 250) {
        const batch = db.batch();
        for (const [ref, data] of writes.slice(start, start + 250)) {
          batch.set(ref, data);
        }
        await batch.commit();
      }
    });
  }

  test(
    'ALICE erases her 667 documents in <=250-op batches; foreign and shared data survive',
    async () => {
      await seedErasureFixture();
      const db = aliceDb();

      // Collect every reference as ALICE, through paths the rules let her
      // read: her owner-scoped collections, her products, her collections.
      const refs = [];
      for (const name of OWNER_COLLECTIONS) {
        const snap = await assertSucceeds(
          db.collection(`owners/${ALICE}/${name}`).get(),
        );
        for (const doc of snap.docs) refs.push(doc.ref);
      }
      const products = await assertSucceeds(
        db.collection('products').where('userId', '==', ALICE).get(),
      );
      for (const doc of products.docs) refs.push(doc.ref);
      const collections = await assertSucceeds(
        db.collection('collections').where('userId', '==', ALICE).get(),
      );
      for (const doc of collections.docs) refs.push(doc.ref);
      refs.push(db.doc(`users/${ALICE}/settings/preferences`));
      refs.push(db.doc(`users/${ALICE}`));
      expect(refs.length).toBe(667);

      // 667 deletes never fit one 500-op WriteBatch: erase in chunks of at
      // most 250 operations, each committed before the next is built.
      for (let start = 0; start < refs.length; start += 250) {
        const batch = db.batch();
        for (const ref of refs.slice(start, start + 250)) {
          batch.delete(ref);
        }
        await assertSucceeds(batch.commit());
      }

      // Every ALICE collection is empty.
      for (const name of OWNER_COLLECTIONS) {
        const snap = await db.collection(`owners/${ALICE}/${name}`).get();
        expect(snap.size).toBe(0);
      }
      expect(
        (await db.collection('products').where('userId', '==', ALICE).get()).size,
      ).toBe(0);
      expect(
        (await db.collection('collections').where('userId', '==', ALICE).get()).size,
      ).toBe(0);
      expect((await db.doc(`users/${ALICE}`).get()).exists).toBe(false);

      // The global product, BOB's history and the shared group's document
      // are untouched.
      expect((await readDoc('products/global-1')).isGlobal).toBe(true);
      expect((await readDoc(`owners/${BOB}/history/bob-1`)).ownerId).toBe(BOB);
      expect(
        (await readDoc('owners/group-1/history/group-1')).ownerId,
      ).toBe('group-1');

      // Erasure is a personal right (D7 / B1): isPersonalOwner(ownerId)
      // never grants another user's or a shared group's documents.
      await assertFails(db.doc(`owners/${BOB}/history/bob-1`).delete());
      await assertFails(db.doc('owners/group-1/history/group-1').delete());
    },
    30000,
  );
});

import { esc, cls, act, icon } from '../tools/html.mjs';

// Meal calendar (exploratory, #196). Views:
//  week   day rows on compact, seven columns from medium; each day lists its
//         meals, a "Plan" slot when empty, and what to use up that day
//  month  7-column grid with meal counts (titles from medium)
//  strip  a selectable week row for pickers (plan-meal sheet)
const SLOT_GLYPH = { Breakfast: 'breakfast_dining', Lunch: 'lunch_dining', Dinner: 'dinner_dining' };

function meal(m) {
  return `<button type="button" class="c-cal__meal${m.fresh ? ' c-cal__meal--fresh' : ''}"${act(m.action)}>${icon(SLOT_GLYPH[m.slot] ?? 'restaurant', { size: 18 })}<span class="c-cal__mealtext"><span class="c-cal__slot">${esc(m.slot)}${m.fresh ? ' · New' : ''}</span><span class="c-cal__mealname">${esc(m.title)}</span></span></button>`;
}

function useUp(list) {
  if (!list || !list.length) return '';
  return `<p class="c-cal__use">${icon('schedule', { size: 16 })}<span>Use: ${list.map((u) => esc(u)).join(', ')}</span></p>`;
}

export default {
  name: 'calendar',
  title: 'Calendar',
  description: 'Week (agenda rows compact, columns wide), month grid and day strip. Today is marked with a filled date and the word "Today"; selected days carry a check. Empty days offer "Plan" (48px). "Use:" lists items expiring that day (#196 expiration surfacing).',
  css: `
.c-cal { display: flex; flex-direction: column; gap: var(--space-8); }
.c-cal__bar { display: flex; align-items: center; gap: var(--space-4); }
.c-cal__range { flex: 1; font: var(--title-medium); letter-spacing: var(--title-medium-ls); }
.c-cal__date { display: inline-flex; flex-direction: column; align-items: center; justify-content: center; width: 48px; flex: none; }
.c-cal__dow { font: var(--label-medium); color: var(--on-surface-variant); text-transform: uppercase; letter-spacing: 0.6px; }
.c-cal__num { width: 36px; height: 36px; border-radius: var(--radius-full); display: inline-flex; align-items: center; justify-content: center; font: var(--title-medium); }
.c-cal__today .c-cal__num { background: var(--primary); color: var(--on-primary); }
.c-cal__todaytag { font: var(--label-small); color: var(--primary); }
.c-cal__meal { display: flex; align-items: center; gap: var(--space-8); min-height: var(--target); padding: var(--space-6) var(--space-12); border-radius: var(--control-radius); background: var(--secondary-container); color: var(--on-secondary-container); text-align: left; width: 100%; }
.c-cal__meal--fresh { outline: 2px solid var(--primary); outline-offset: -2px; }
.c-cal__mealtext { display: flex; flex-direction: column; min-width: 0; }
.c-cal__slot { font: var(--label-small); letter-spacing: var(--label-small-ls); opacity: 0.9; }
.c-cal__mealname { font: var(--label-large); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-cal__plan { display: flex; align-items: center; gap: var(--space-6); min-height: var(--target); padding: 0 var(--space-12); border: 1px dashed var(--outline); border-radius: var(--control-radius); color: var(--link); font: var(--label-large); width: 100%; }
.c-cal__plan .ico { font-size: 18px; }
.c-cal__use { display: flex; align-items: flex-start; gap: var(--space-4); font: var(--body-small); letter-spacing: var(--body-small-ls); color: var(--on-surface-variant); }
.c-cal__use .ico { margin-top: 0; }

/* week, compact: agenda rows */
.c-cal--week-rows .c-cal__days > * + * { border-top: 1px solid var(--outline-variant); }
.c-cal__row { display: flex; gap: var(--space-12); padding: var(--space-8) 0; }
.c-cal__rowbody { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: var(--space-6); justify-content: center; }

/* week, wide: columns */
.c-cal--week-cols .c-cal__days { display: grid; grid-template-columns: repeat(7, minmax(0, 1fr)); gap: var(--space-8); }
.c-cal__col { display: flex; flex-direction: column; gap: var(--space-8); padding: var(--space-8); border-radius: var(--control-radius); background: var(--surface-container-low); min-height: 220px; border: 1px solid var(--card-border); }
.c-cal__col.c-cal__today { outline: 2px solid var(--primary); outline-offset: -2px; }
.c-cal__col .c-cal__date { flex-direction: row; gap: var(--space-6); width: auto; justify-content: flex-start; }
.c-cal__col .c-cal__plan { justify-content: center; padding: 0 var(--space-6); }
.c-cal__col .c-cal__meal { padding: var(--space-6) var(--space-8); }
.c-cal__col .c-cal__meal > .ico { display: none; }
.c-cal__col .c-cal__mealname { white-space: normal; }

/* month */
.c-cal__grid { display: grid; grid-template-columns: repeat(7, minmax(0, 1fr)); gap: 2px; }
.c-cal__head { text-align: center; font: var(--label-medium); color: var(--on-surface-variant); padding: var(--space-4) 0; text-transform: uppercase; }
.c-cal__cell { display: flex; flex-direction: column; align-items: center; gap: 2px; min-height: 56px; padding: var(--space-4) 2px; border-radius: var(--control-radius); color: inherit; }
.c-cal__cell:hover { background: var(--hover-overlay); }
.c-cal__cell--out { color: var(--on-surface-variant); opacity: 0.55; }
.c-cal__cell--out.c-cal__today { opacity: 1; }
.c-cal__cell .c-cal__num { width: 32px; height: 32px; font: var(--label-large); }
.c-cal__cell.c-cal__today .c-cal__num { background: var(--primary); color: var(--on-primary); }
.c-cal__count { display: inline-flex; align-items: center; gap: 2px; font: var(--label-small); color: var(--on-secondary-container); background: var(--secondary-container); border-radius: var(--radius-full); padding: 0 6px; }
.c-cal__count .ico { font-size: 12px; }
.c-cal__exp { font: var(--label-small); color: var(--on-caution-container); background: var(--caution-container); border-radius: var(--radius-full); padding: 0 6px; display: inline-flex; align-items: center; gap: 2px; }
.c-cal__exp .ico { font-size: 12px; }
.c-cal--month-wide .c-cal__cell { min-height: 104px; align-items: stretch; padding: var(--space-6); background: var(--surface-container-low); border-radius: var(--chip-radius); }
.c-cal--month-wide .c-cal__grid { gap: var(--space-4); }
.c-cal--month-wide .c-cal__cell .c-cal__num { align-self: flex-start; }
.c-cal--month-wide .c-cal__exp { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 100%; }
.c-cal__mini { font: var(--label-medium); background: var(--secondary-container); color: var(--on-secondary-container); border-radius: 4px; padding: 2px 6px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; text-align: left; }
.c-cal__legend { display: flex; flex-wrap: wrap; gap: var(--space-12); font: var(--body-small); color: var(--on-surface-variant); }
.c-cal__legend span { display: inline-flex; align-items: center; gap: var(--space-4); }

/* strip */
.c-cal__strip { display: grid; grid-template-columns: repeat(7, minmax(0, 1fr)); gap: var(--space-4); }
.c-cal__pick { display: flex; flex-direction: column; align-items: center; gap: 2px; min-height: 64px; padding: var(--space-6) 0; border-radius: var(--control-radius); border: 1px solid var(--outline-variant); color: inherit; position: relative; }
.c-cal__pick .c-cal__num { width: auto; height: auto; font: var(--title-small); }
.c-cal__pick--on { background: var(--primary); color: var(--on-primary); border-color: var(--primary); }
.c-cal__pick--on .c-cal__dow { color: var(--on-primary); }
.c-cal__pick .c-cal__dot { width: 6px; height: 6px; border-radius: 3px; background: var(--on-surface-variant); }
.c-cal__pick--on .c-cal__dot { background: var(--on-primary); }
.c-cal__pick .ico { font-size: 16px; }
`,
  render(p, x) {
    const wide = x.size !== 'compact';
    const view = p.view ?? 'week';
    const nav = p.range
      ? `<div class="c-cal__bar">${x.c.button({ kind: 'icon', icon: 'chevron_left', ariaLabel: 'Previous', action: p.actionPrev })}<h2 class="c-cal__range">${esc(p.range)}</h2>${x.c.button({ kind: 'icon', icon: 'chevron_right', ariaLabel: 'Next', action: p.actionNext })}</div>`
      : '';
    const dateBlock = (d) => `<span class="c-cal__date"><span class="c-cal__dow">${esc(d.dow)}</span><span class="c-cal__num">${esc(d.date)}</span>${d.today ? '<span class="c-cal__todaytag">Today</span>' : ''}</span>`;
    const planBtn = (d) => `<button type="button" class="c-cal__plan"${act(d.planAction)} aria-label="Plan a meal for ${esc(d.dow)} ${esc(d.date)}">${icon('add')}<span>${esc(d.planLabel ?? 'Plan')}</span></button>`;

    if (view === 'strip') {
      const picks = p.days
        .map((d) => `<button type="button" class="${cls('c-cal__pick', d.selected && 'c-cal__pick--on')}" aria-pressed="${d.selected ? 'true' : 'false'}" aria-label="${esc(d.dow)} ${esc(d.date)}${d.meals?.length ? `, ${d.meals.length} planned` : ''}"${act(d.action)}><span class="c-cal__dow">${esc(d.dow)}</span><span class="c-cal__num">${esc(d.date)}</span>${d.selected ? icon('check', { size: 16 }) : d.meals?.length ? '<span class="c-cal__dot" aria-hidden="true"></span>' : ''}</button>`)
        .join('');
      return `<div class="c-cal c-cal--strip"><div class="c-cal__strip">${picks}</div></div>`;
    }

    if (view === 'month') {
      const heads = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].map((h) => `<div class="c-cal__head" aria-hidden="true">${wide ? h : h[0]}</div>`).join('');
      const cells = p.cells
        .map((c) => {
          const meals = c.meals ?? [];
          const marks = wide
            ? meals.map((m) => `<span class="c-cal__mini">${esc(m)}</span>`).join('') + (c.expiring ? `<span class="c-cal__exp">${icon('schedule')}${esc(c.expiring)} expiring</span>` : '')
            : (meals.length ? `<span class="c-cal__count">${icon('dinner_dining')}${meals.length}</span>` : '') + (c.expiring ? `<span class="c-cal__exp">${icon('schedule')}${esc(c.expiring)}</span>` : '');
          const label = `${c.date}${c.today ? ', today' : ''}${meals.length ? `, ${meals.length} planned` : ''}${c.expiring ? `, ${c.expiring} expiring` : ''}`;
          return `<button type="button" class="${cls('c-cal__cell', c.out && 'c-cal__cell--out', c.today && 'c-cal__today')}" aria-label="${esc(label)}"${act(c.action)}><span class="c-cal__num">${esc(c.date)}</span>${marks}</button>`;
        })
        .join('');
      const legend = `<div class="c-cal__legend"><span><span class="c-cal__count">${icon('dinner_dining')}1</span> planned meals</span><span><span class="c-cal__exp">${icon('schedule')}2</span> items expiring</span></div>`;
      return `<div class="${cls('c-cal', 'c-cal--month', wide && 'c-cal--month-wide')}">${nav}<div class="c-cal__grid">${heads}${cells}</div>${wide ? '' : legend}</div>`;
    }

    const days = p.days
      .map((d) => {
        const body = (d.meals ?? []).map(meal).join('') + (d.meals?.length ? '' : planBtn(d)) + useUp(d.use);
        return wide
          ? `<div class="${cls('c-cal__col', d.today && 'c-cal__today')}">${dateBlock(d)}${body}</div>`
          : `<div class="${cls('c-cal__row', d.today && 'c-cal__today')}">${dateBlock(d)}<div class="c-cal__rowbody">${body}</div></div>`;
      })
      .join('');
    return `<div class="${cls('c-cal', wide ? 'c-cal--week-cols' : 'c-cal--week-rows')}">${nav}<div class="c-cal__days">${days}</div></div>`;
  },
  states: [
    { id: 'week', label: 'Week, compact', width: 380, props: (fx) => ({ view: 'week', range: '30 Nov – 6 Dec', days: fx.week.map((d) => ({ ...d, planAction: 'plan' })) }) },
    { id: 'week-wide', label: 'Week, expanded', size: 'expanded', width: 960, props: (fx) => ({ view: 'week', range: '30 Nov – 6 Dec', days: fx.week.map((d, i) => ({ ...d, planAction: 'plan', meals: i === 4 ? [{ slot: 'Dinner', title: 'Taco Friday', fresh: true }] : d.meals })) }) },
    { id: 'month', label: 'Month, compact', width: 380, props: (fx) => ({ view: 'month', range: 'December 2026', cells: fx.month.map((c) => ({ ...c, today: c.date === '30' && c.out })) }) },
    { id: 'month-wide', label: 'Month, expanded', size: 'expanded', width: 960, props: (fx) => ({ view: 'month', range: 'December 2026', cells: fx.month.map((c) => ({ ...c, today: c.date === '30' && c.out })) }) },
    { id: 'strip', label: 'Day strip (picker), Friday selected', width: 380, props: (fx) => ({ view: 'strip', days: fx.week.map((d) => ({ ...d, selected: d.dow === 'Fri' })) }) },
  ],
};

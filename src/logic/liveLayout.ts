// Turns a designed restaurant layout into what the live seating logic works with. Plain functions, no UI.

import type { EventState, Layout, RestaurantLayout } from '../types'
import { activeFamilies, tableStatus } from './seating'
import { groupBox, toTable, DESIGN_CHAIR_RADIUS } from './designTables'

/** The designed layout in the shape `logic/seating.ts` expects (tables with chair lists). */
export function toLiveLayout(layout: RestaurantLayout): Layout {
  return {
    width: layout.width,
    height: layout.height,
    tables: layout.tables.map(toTable),
    sections: layout.sections.map((s) => {
      const box = groupBox(
        layout.tables.filter((t) => t.sectionId === s.id),
        DESIGN_CHAIR_RADIUS,
        0,
      )
      return { id: s.id, name: s.name, labelX: box?.minX ?? 0, labelY: box?.minY ?? 0 }
    }),
    features: layout.features.map((f) => ({
      id: f.id,
      label: f.label,
      x: f.x - f.width / 2,
      y: f.y - f.height / 2,
      width: f.width,
      height: f.height,
    })),
  }
}

export interface HeldGroup {
  name: string
  tableIds: string[]
  partySize: number
}

/**
 * VIP and Big group tables are held for their party during service.
 * - Big group tables made into a group together (same groupId) are ONE party, named or not.
 * - Otherwise tables with the same name form one party (e.g. two VIP tables for "Mayor Kealoha");
 *   an unnamed table is held on its own.
 */
export function heldGroups(layout: RestaurantLayout): HeldGroup[] {
  const groups = new Map<string, HeldGroup>()
  for (const t of layout.tables) {
    if (t.kind === 'regular') continue
    const name = t.guestName.trim()
    const key =
      t.kind === 'group' && t.groupId ? `grp:${t.groupId}` : name ? `${t.kind}:${name.toLowerCase()}` : `table:${t.id}`
    const g = groups.get(key) ?? { name: '', tableIds: [], partySize: 0 }
    // The party's name: the first name found on any of its tables.
    if (!g.name && name) g.name = name
    g.tableIds.push(t.id)
    g.partySize += t.seats
    groups.set(key, g)
  }
  for (const [key, g] of groups) {
    if (g.name) continue
    const first = layout.tables.find((t) => t.id === g.tableIds[0])
    const names = g.tableIds.map((id) => layout.tables.find((t) => t.id === id)?.name ?? id)
    g.name = key.startsWith('vip:') || first?.kind === 'vip' ? 'VIP' : `Big group ${names.length > 1 ? `${names[0]}–${names[names.length - 1]}` : names[0]}`
  }
  return [...groups.values()]
}

/** Tables with guests sitting or a party seated right now. */
export function occupiedTableIds(event: EventState): Set<string> {
  const ids = new Set(activeFamilies(event.families).map((f) => f.tableId))
  for (const r of event.reservations) if (r.status === 'seated') r.tableIds.forEach((id) => ids.add(id))
  return ids
}

/** Guests sitting right now (walk-in families + seated parties). */
export function guestsSeated(event: EventState): number {
  const walkIns = activeFamilies(event.families).reduce((sum, f) => sum + f.guestCount, 0)
  const parties = event.reservations.filter((r) => r.status === 'seated').reduce((sum, r) => sum + r.partySize, 0)
  return walkIns + parties
}

/**
 * Guests who came today: every walk-in family, still sitting OR already left ("done"), plus every party
 * that was seated (still sitting or left). Leaving doesn't lower this: a family that leaves isn't deleted,
 * it's only marked "done" and keeps its guest count. Undoing a mistake (removing a family, or a party
 * back to "not seated yet") does lower it.
 */
export function guestsArrived(event: EventState): number {
  const walkIns = event.families.reduce((sum, f) => sum + f.guestCount, 0)
  const parties = event.reservations.filter((r) => r.status !== 'reserved').reduce((sum, r) => sum + r.partySize, 0)
  return walkIns + parties
}

/** "Count of the day": guests still expected (typed count minus arrivals). Negative = that many over. Null = no count set. */
export function countOfTheDay(event: EventState): number | null {
  return event.expectedGuests === null ? null : event.expectedGuests - guestsArrived(event)
}

/**
 * Empty chairs on REGULAR tables right now (VIP and big group tables never count). Same rule as the old
 * "seats open": wheelchair seats count, extra highchairs don't, a reserved table counts 0 until it's free.
 * Shared tables: the chairs nobody sits on count.
 */
export function availableRegularSeats(layout: RestaurantLayout, live: Layout, event: EventState): number {
  const regular = new Set(layout.tables.filter((t) => t.kind === 'regular').map((t) => t.id))
  return live.tables
    .filter((t) => regular.has(t.id))
    .reduce((sum, t) => sum + tableStatus(t, event.families, event.reservations).remaining, 0)
}

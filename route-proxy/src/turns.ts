/**
 * Turn types, matching Core.TURN_* in the Monkey C app. These values are
 * persisted in the wire format, so they must stay stable.
 */
export const TURN = {
  NONE: 0,
  LEFT: 1,
  RIGHT: 2,
  SLIGHT_LEFT: 3,
  SLIGHT_RIGHT: 4,
  SHARP_LEFT: 5,
  SHARP_RIGHT: 6,
  STRAIGHT: 7,
  UTURN: 8,
  ARRIVE: 9,
} as const;

/**
 * Map a RideWithGPS course-point type to ours.
 *
 * Deliberately tolerant: matched case-insensitively on substrings rather than
 * against an exact enumeration, because RideWithGPS's vocabulary is not
 * guaranteed stable and a cue arriving in an unexpected shape must not vanish.
 * An unknown *directional* cue degrades to STRAIGHT — a turn drawn with the
 * wrong arrow still tells you a turn is coming, which a dropped cue does not.
 *
 * Non-navigational course points (food, water, summits, POIs) return null and
 * are filtered out. They are useful data but they are not turns, and putting
 * them in the turn banner would train you to ignore it.
 *
 * The mapping lives here rather than on the device so that adapting to a
 * RideWithGPS change is a Worker deploy, not a firmware sideload.
 */
export function mapTurn(raw: string | null | undefined): number | null {
  if (!raw) return null;
  const t = String(raw).toLowerCase().replace(/[_-]/g, " ").trim();

  if (t.includes("u turn") || t.includes("uturn")) return TURN.UTURN;

  if (t.includes("slight")) {
    if (t.includes("left")) return TURN.SLIGHT_LEFT;
    if (t.includes("right")) return TURN.SLIGHT_RIGHT;
  }
  if (t.includes("sharp")) {
    if (t.includes("left")) return TURN.SHARP_LEFT;
    if (t.includes("right")) return TURN.SHARP_RIGHT;
  }

  if (t.includes("left")) return TURN.LEFT;
  if (t.includes("right")) return TURN.RIGHT;

  if (t.includes("straight") || t.includes("continue")) return TURN.STRAIGHT;
  if (t.includes("end") || t.includes("finish") || t.includes("arrive")) return TURN.ARRIVE;

  // Known non-navigational course points: real data, but not turns.
  const notATurn = [
    "food", "water", "rest", "summit", "danger", "control",
    "generic", "start", "photo", "hospital", "bike shop", "poi",
  ];
  if (notATurn.some((k) => t.includes(k))) return null;

  return TURN.STRAIGHT;
}

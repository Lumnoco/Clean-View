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
  /** A cue is here, but its manoeuvre did not map. Never rendered as an arrow. */
  UNKNOWN: 10,
} as const;

/**
 * Map a RideWithGPS course-point type to ours.
 *
 * Deliberately tolerant: matched case-insensitively on substrings rather than
 * against an exact enumeration, because RideWithGPS's vocabulary is not
 * guaranteed stable and a cue arriving in an unexpected shape must not vanish.
 * An unrecognised navigational cue therefore degrades to UNKNOWN, which the
 * device draws as a ringed question mark.
 *
 * It used to degrade to STRAIGHT, on the reasoning that a turn drawn with the
 * wrong arrow still says a turn is coming. That is wrong, and the device's own
 * TURN_UNKNOWN comment says why: a straight-on arrow is not a vaguer
 * instruction, it is a confident instruction to ride past the junction you were
 * supposed to turn at. "Something happens here and I cannot read it" is both
 * honest and actionable — the rider looks up. UNKNOWN carries the distance and
 * the street name exactly as any other cue does.
 *
 * Non-navigational course points (food, water, summits, POIs) return null and
 * are filtered out. They are useful data but they are not turns, and putting
 * them in the turn banner would train you to ignore it.
 *
 * That filter runs *first*, before any substring match, because these are
 * whole-word names of a category while the directional tests are substrings:
 * "Right of way", "Bright Angel", "Water on the right" all contain "right" and
 * would otherwise arrive as a turn cue, drawing an arrow and sounding a tone at
 * a junction that does not exist.
 *
 * The mapping lives here rather than on the device so that adapting to a
 * RideWithGPS change is a Worker deploy, not a firmware sideload.
 */
export function mapTurn(raw: string | null | undefined): number | null {
  if (!raw) return null;
  const t = String(raw).toLowerCase().replace(/[_-]/g, " ").trim();

  // Known non-navigational course points: real data, but not turns. Checked
  // before the directional substrings, which would otherwise claim anything
  // merely containing "left" or "right".
  const notATurn = [
    "food", "water", "rest", "summit", "danger", "control",
    "generic", "start", "photo", "hospital", "bike shop", "poi",
  ];
  if (notATurn.some((k) => t.includes(k))) return null;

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

  // Not "straight" — see above. The junction is real, the manoeuvre is not
  // readable, and saying so is the only honest answer.
  return TURN.UNKNOWN;
}

/**
 * Strip the instruction verb from a cue, leaving the street name.
 *
 * RideWithGPS gives "Turn right onto Northeast 58th Street". The banner draws
 * an arrow, so the verb is redundant — and at 246px the name is what gets
 * truncated away, which is the half you actually read at a junction.
 *
 * Anything without a recognisable prefix is left alone: a cue we do not
 * understand is better shown verbatim than mangled.
 */
export function cueName(raw: string | null | undefined): string {
  if (!raw) return "";
  const s = String(raw).trim();

  const onto = s.match(/\bonto\s+(.+)$/i);
  if (onto && onto[1]) return onto[1].trim();

  // "Turn right", "Keep left" with no street: the arrow says it all.
  if (/^(turn|keep|bear|continue|go)\b/i.test(s) && s.split(/\s+/).length <= 3) return "";

  return s;
}

/**
 * Trim to fit the banner, on a word boundary.
 *
 * A hard slice leaves things like "Keep right and drive toward ", which reads
 * as a rendering fault rather than an abbreviation. Cutting at a space and
 * adding an ellipsis at least looks deliberate.
 */
export function fitCue(name: string, max: number): string {
  if (name.length <= max) return name;
  const cut = name.slice(0, max);
  const space = cut.lastIndexOf(" ");
  const base = space > max * 0.5 ? cut.slice(0, space) : cut;
  return base.replace(/[\s,.;:-]+$/, "") + "\u2026";
}

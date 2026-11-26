import { describe, expect, it } from "vitest";
import { mapTurn, TURN } from "../src/turns";

describe("mapTurn", () => {
  it("maps the plain directions", () => {
    expect(mapTurn("Left")).toBe(TURN.LEFT);
    expect(mapTurn("Right")).toBe(TURN.RIGHT);
    expect(mapTurn("Straight")).toBe(TURN.STRAIGHT);
  });

  it("prefers the qualified direction over the bare one", () => {
    // "Slight Left" contains "left"; the qualifier must win or every slight
    // turn silently becomes a square one.
    expect(mapTurn("Slight Left")).toBe(TURN.SLIGHT_LEFT);
    expect(mapTurn("Slight Right")).toBe(TURN.SLIGHT_RIGHT);
    expect(mapTurn("Sharp Left")).toBe(TURN.SHARP_LEFT);
    expect(mapTurn("Sharp Right")).toBe(TURN.SHARP_RIGHT);
  });

  it("tolerates separators and casing", () => {
    expect(mapTurn("slight_left")).toBe(TURN.SLIGHT_LEFT);
    expect(mapTurn("SHARP-RIGHT")).toBe(TURN.SHARP_RIGHT);
    expect(mapTurn("  Left  ")).toBe(TURN.LEFT);
  });

  it("handles u-turns however they are spelled", () => {
    expect(mapTurn("U-turn")).toBe(TURN.UTURN);
    expect(mapTurn("uturn")).toBe(TURN.UTURN);
    expect(mapTurn("U Turn")).toBe(TURN.UTURN);
  });

  it("drops course points that are not turns", () => {
    // Real data, but putting a water stop in the turn banner would train the
    // rider to ignore it.
    for (const t of ["Water", "Food", "Summit", "Danger", "Start", "Photo"]) {
      expect(mapTurn(t)).toBeNull();
    }
  });

  it("drops a non-turn even when its type contains a direction", () => {
    // The directional tests are substrings, so anything merely containing
    // "left" or "right" used to be claimed as a turn before the non-turn list
    // was ever consulted — a banner, an arrow and a tone at a junction that
    // does not exist. The list is checked first now, which is also what makes
    // adding to it work at all.
    expect(mapTurn("Water on the right")).toBeNull();
    expect(mapTurn("Rest stop, left side of road")).toBeNull();
    expect(mapTurn("Danger: traffic from the left")).toBeNull();
  });

  it("still maps a direction that only resembles a non-turn word", () => {
    // "Right Fork" is a real manoeuvre and must survive the reordering.
    expect(mapTurn("Right Fork")).toBe(TURN.RIGHT);
    expect(mapTurn("Slight Left Fork")).toBe(TURN.SLIGHT_LEFT);
  });

  it("degrades an unreadable manoeuvre to UNKNOWN, never to STRAIGHT", () => {
    // An unreadable manoeuvre is not a straight-on manoeuvre.
    expect(mapTurn("Roundabout exit 3")).toBe(TURN.UNKNOWN);
    // The point of the change: a confident go-straight arrow at an unreadable
    // junction tells the rider to ride past the turn they meant to take.
    expect(mapTurn("Roundabout exit 3")).not.toBe(TURN.STRAIGHT);
    // An explicit straight-on is still straight on.
    expect(mapTurn("Continue")).toBe(TURN.STRAIGHT);
    // And a cue that is not navigational at all is still dropped, not UNKNOWN.
    expect(mapTurn("Water on the right")).toBeNull();
  });

  it("returns null for nothing at all", () => {
    expect(mapTurn(null)).toBeNull();
    expect(mapTurn(undefined)).toBeNull();
    expect(mapTurn("")).toBeNull();
  });
});

import { cueName } from "../src/turns";

describe("cueName", () => {
  it("keeps the street and drops the verb", () => {
    expect(cueName("Turn right onto Northeast 58th Street")).toBe("Northeast 58th Street");
    expect(cueName("Keep left onto Fuhrman Avenue East")).toBe("Fuhrman Avenue East");
    expect(cueName("Continue onto Lake Washington Boulevard")).toBe("Lake Washington Boulevard");
  });

  it("empties a bare manoeuvre, since the arrow already says it", () => {
    expect(cueName("Turn right")).toBe("");
    expect(cueName("Keep left")).toBe("");
  });

  it("leaves anything unrecognised verbatim", () => {
    // Better shown whole than mangled by a rule that does not fit.
    expect(cueName("At roundabout, take exit 2")).toBe("At roundabout, take exit 2");
    expect(cueName("Cattle grid")).toBe("Cattle grid");
  });

  it("handles nothing at all", () => {
    expect(cueName(null)).toBe("");
    expect(cueName("")).toBe("");
  });
});

import { fitCue } from "../src/turns";

describe("fitCue", () => {
  it("leaves short names alone", () => {
    expect(fitCue("Latona Avenue", 28)).toBe("Latona Avenue");
  });

  it("cuts on a word boundary, not mid-word", () => {
    // "Keep right and drive toward " looked like a rendering fault.
    const out = fitCue("Keep right and drive toward Lake Union", 28);
    expect(out.endsWith("…")).toBe(true);
    expect(out.length).toBeLessThanOrEqual(29);
    expect(out).not.toMatch(/\s…$/);
  });

  it("falls back to a hard cut when one word is longer than the budget", () => {
    const out = fitCue("Llanfairpwllgwyngyllgogerychwyrndrobwll", 12);
    expect(out.length).toBeLessThanOrEqual(13);
    expect(out.endsWith("…")).toBe(true);
  });
});

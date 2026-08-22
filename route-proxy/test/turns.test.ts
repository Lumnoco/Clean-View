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

  it("degrades an unknown direction rather than dropping it", () => {
    // A turn drawn with the wrong arrow still says a turn is coming.
    expect(mapTurn("Roundabout exit 3")).toBe(TURN.STRAIGHT);
  });

  it("returns null for nothing at all", () => {
    expect(mapTurn(null)).toBeNull();
    expect(mapTurn(undefined)).toBeNull();
    expect(mapTurn("")).toBeNull();
  });
});

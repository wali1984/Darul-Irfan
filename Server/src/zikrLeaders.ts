/** Who leads the live Zikr, as every screen says it: a small heading over a
 *  larger name, with the name's small letters after it where it has them
 *  (owner 2026-12-08). The wording is the owner's of that day, the Sheikh's
 *  name as the owner typed it; on a Khalifa's day the heading says "Zikr led
 *  by", because the name stands beside the Sheikh's picture. The texts live
 *  here, so a change of wording is a server deploy and never an app build.
 *  The relay names the leader by `key` (POST /v1/service/groups/{id}/leader). */
export interface ZikrLeader { key: string; heading: string; name: string; suffix?: string }

export const ZIKR_LEADERS: ZikrLeader[] = [
  { key: "sheikh", heading: "Sheikh-ul-Mukarram", name: "Hazrat Abdul Qadeer Awan", suffix: "MZA" },
  { key: "ghazi-faiz", heading: "Zikr led by Khalifa-e-Majaz", name: "Ghazi Faiz" },
  { key: "haleem", heading: "Zikr led by Khalifa-e-Majaz", name: "Haleem" },
];

/** The leader a key names; undefined for anything else, a stored key no longer in the list included. */
export const zikrLeader = (key: unknown): ZikrLeader | undefined =>
  typeof key === "string" ? ZIKR_LEADERS.find(leader => leader.key === key) : undefined;

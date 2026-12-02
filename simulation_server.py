#!/usr/bin/env python3
"""
Autopilot brain for the Godot oval track.

Godot only renders. This process owns traffic, lane keeping, and overtaking.
Run this FIRST, then press Play in Godot.

    conda activate vr_av
    python simulation_server.py
"""

from __future__ import annotations

import base64
import json
import math
import socket
import time

import cv2

from opencv_perception_demo import generate_test_frame

HOST = "127.0.0.1"
LISTEN_PORT = 4242
GODOT_PORT = 4243

# Fitted to track_environment.glb. Distance is meters along the oval,
# including the two straights. An angle-only path jumps ~45m at each straight.
TRACK_RADIUS = 40.15
TRACK_STRAIGHT = 45.0
HALF_STRAIGHT = TRACK_STRAIGHT * 0.5
LANE_RIGHT = 2.05
LANE_LEFT = -2.05
PERIMETER = 2.0 * math.pi * TRACK_RADIUS + 2.0 * TRACK_STRAIGHT
# East straight, beside the exit road. Cars approach this point heading +Z.
SIGNAL_S = (2.0 * math.pi * TRACK_RADIUS + TRACK_STRAIGHT) + HALF_STRAIGHT
SIGNAL_GREEN = 12.0
SIGNAL_YELLOW = 3.0
SIGNAL_RED = 9.0
# Middle of the west straight, right lane. Far from the signal so both can be on.
OBSTACLE_S = math.pi * TRACK_RADIUS + HALF_STRAIGHT
# East straight, just before the stop line. z = -6 when this arc length is reached.
CROSS_S = (2.0 * math.pi * TRACK_RADIUS + TRACK_STRAIGHT) + 18.0
PED_OUTER_X = 46.5
PED_INNER_X = 33.5
PED_ROAD_MIN = 36.2
PED_ROAD_MAX = 44.3


def track_frame(s: float) -> tuple[float, float, float, float, float, float]:
    """Position and forward/right axes at arc-length s (meters)."""
    r = TRACK_RADIUS
    length = TRACK_STRAIGHT
    s = s % PERIMETER
    upper = math.pi * r
    left = upper + length
    lower = left + math.pi * r
    if s < upper:
        theta = s / r
        x = r * math.cos(theta)
        z = HALF_STRAIGHT + r * math.sin(theta)
        tx, tz = -math.sin(theta), math.cos(theta)
    elif s < left:
        u = (s - upper) / length
        x = -r
        z = HALF_STRAIGHT - u * length
        tx, tz = 0.0, -1.0
    elif s < lower:
        theta = math.pi + (s - left) / r
        x = r * math.cos(theta)
        z = -HALF_STRAIGHT + r * math.sin(theta)
        tx, tz = -math.sin(theta), math.cos(theta)
    else:
        u = (s - lower) / length
        x = r
        z = -HALF_STRAIGHT + u * length
        tx, tz = 0.0, 1.0
    mag = math.hypot(tx, tz) or 1.0
    tx, tz = tx / mag, tz / mag
    rx, rz = tz, -tx
    return x, z, tx, tz, rx, rz


def track_pose(s: float, lane: float) -> tuple[list[float], list[float]]:
    x, z, tx, tz, rx, rz = track_frame(s)
    pos = [x + rx * lane, 0.0, z + rz * lane]
    look = [pos[0] + tx * 8.0, 0.0, pos[2] + tz * 8.0]
    return pos, look


def fwd_m(from_s: float, to_s: float) -> float:
    return (to_s - from_s) % PERIMETER


def lerp(a: float, b: float, w: float) -> float:
    return a + (b - a) * w


class Car:
    def __init__(self, car_id: str, model: str, t: float, lane: float, speed: float, ego: bool = False):
        self.id = car_id
        self.model = model
        self.t = t
        self.lane = lane
        self.home_lane = lane
        self.speed = speed
        self.cruise = speed
        self.ego = ego
        self.mode = "LANE_KEEP"
        self.blinker = ""
        self.pass_id = None
        self.steer_deg = 0.0
        self.prev_lane = lane
        self.mode_time = 0.0

    def snapshot(self) -> dict:
        pos, look = track_pose(self.t, self.lane)
        return {
            "id": self.id,
            "model": self.model,
            "pos": [round(v, 4) for v in pos],
            "look": [round(v, 4) for v in look],
            "speed_kph": round(self.speed * 3.6, 1),
            "steer_deg": round(self.steer_deg, 1),
            "mode": self.mode,
            "blinker": self.blinker,
            "ego": self.ego,
        }


class Pedestrian:
    def __init__(self, ped_id: str, delay: float, z: float) -> None:
        self.id = ped_id
        self.delay = delay
        self.z = z
        self.x = PED_OUTER_X
        self.direction = -1.0
        self.walking = False
        self.on_road = False

    def reset(self) -> None:
        self.x = PED_OUTER_X
        self.direction = -1.0
        self.walking = False
        self.on_road = False

    def snapshot(self) -> dict:
        pos = [round(self.x, 3), 0.0, round(self.z, 3)]
        look = [round(self.x + self.direction, 3), 0.0, round(self.z, 3)]
        return {
            "id": self.id,
            "pos": pos,
            "look": look,
            "on_road": self.on_road,
            "walking": self.walking,
        }


class AutopilotWorld:
    def __init__(self) -> None:
        self.cars: list[Car] = [
            Car("ego", "sedan", 8.0, LANE_RIGHT, 15.0, ego=True),
            Car("npc0", "suv", 70.0, LANE_RIGHT, 8.2),
            Car("npc1", "taxi", 165.0, LANE_RIGHT, 8.6),
            Car("npc2", "police", 240.0, LANE_LEFT, 13.5),
            Car("npc3", "van", 300.0, LANE_RIGHT, 8.0),
            Car("npc4", "sedan", 118.0, LANE_LEFT, 11.2),
            Car("npc5", "suv", 205.0, LANE_RIGHT, 9.0),
            Car("npc6", "taxi", 42.0, LANE_LEFT, 12.4),
            Car("npc7", "van", 140.0, LANE_RIGHT, 8.4),
            Car("npc8", "police", 278.0, LANE_LEFT, 10.8),
        ]
        self.ego = self.cars[0]
        self.manual = False
        self.manual_steer = 0.0
        self.manual_throttle = 0.0

        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind((HOST, LISTEN_PORT))
        self.sock.setblocking(False)
        self.lane_jpeg = ""
        self._lane_timer = 0.0
        self.signal_enabled = False
        self.signal_state = "off"
        self.signal_timer = 0.0
        self.obstacle_enabled = False
        self.obstacle_passers: set[str] = set()
        self.pedestrian_enabled = False
        self.pedestrians = [
            Pedestrian("ped0", 0.4, -3.4),
            Pedestrian("ped1", 2.2, -4.8),
        ]

    def others(self, car: Car) -> list[Car]:
        return [c for c in self.cars if c is not car]

    def closest_ahead(self, car: Car, lane: float, max_m: float = 45.0) -> tuple[Car | None, float]:
        best = None
        best_d = max_m
        for o in self.others(car):
            if abs(o.lane - lane) > 1.15:
                continue
            d = fwd_m(car.t, o.t)
            if 1.5 < d < best_d:
                best, best_d = o, d
        return best, best_d

    def lane_clear(self, car: Car, lane: float, back_m: float, fwd_m_lim: float) -> bool:
        for o in self.others(car):
            if abs(o.lane - lane) > 1.15:
                continue
            if fwd_m(car.t, o.t) < fwd_m_lim or fwd_m(o.t, car.t) < back_m:
                return False
        return True

    def poll_godot(self) -> None:
        try:
            while True:
                data, _ = self.sock.recvfrom(2048)
                msg = json.loads(data.decode("utf-8"))
                if "signal_enabled" in msg:
                    enabled = bool(msg["signal_enabled"])
                    if enabled != self.signal_enabled:
                        self.signal_enabled = enabled
                        self.signal_state = "green" if enabled else "off"
                        self.signal_timer = 0.0
                        print(f"[Signal] {'ON' if enabled else 'OFF'}")
                if "obstacle_enabled" in msg:
                    enabled = bool(msg["obstacle_enabled"])
                    if enabled != self.obstacle_enabled:
                        self.obstacle_enabled = enabled
                        self._set_obstacle(enabled)
                        print(f"[Obstacle] {'ON' if enabled else 'OFF'}")
                if "pedestrian_enabled" in msg:
                    enabled = bool(msg["pedestrian_enabled"])
                    if enabled != self.pedestrian_enabled:
                        self.pedestrian_enabled = enabled
                        if not enabled:
                            for ped in self.pedestrians:
                                ped.reset()
                        print(f"[Pedestrians] {'ON' if enabled else 'OFF'}")
                if "manual_override" in msg:
                    self.manual = bool(msg["manual_override"])
                if self.manual:
                    if "steer" in msg:
                        self.manual_steer = float(msg["steer"])
                    if "throttle" in msg:
                        self.manual_throttle = float(msg["throttle"])
        except BlockingIOError:
            pass
        except ConnectionResetError:
            pass
        except Exception as exc:
            print(f"[IPC] {exc}")

    def step_ego(self, dt: float) -> None:
        ego = self.ego
        if self.manual:
            ego.mode = "MANUAL"
            ego.blinker = ""
            ego.cruise = max(0.0, min(22.0, 14.0 * max(0.0, self.manual_throttle)))
            ego.speed = lerp(ego.speed, ego.cruise, min(1.0, 2.0 * dt))
            ego.lane = max(-3.1, min(3.1, ego.lane + self.manual_steer * 4.5 * dt))
            return

        ego.mode_time += dt

        if ego.mode == "LANE_KEEP":
            ego.blinker = ""
            ego.cruise = 15.0
            lead, dist = self.closest_ahead(ego, LANE_RIGHT, 34.0)
            blocked_left = not self.lane_clear(ego, LANE_LEFT, back_m=8.0, fwd_m_lim=20.0)
            light_ahead = self.signal_enabled and self.signal_state != "green" and self.dist_to_signal(ego.t) < 45.0
            crossing_close = self.peds_on_road() and self.dist_to_cross(ego.t) < 40.0
            if lead is not None and dist < 28.0 and lead.speed < ego.cruise - 1.0 and not blocked_left and not light_ahead and not crossing_close:
                ego.mode = "OVERTAKE"
                ego.pass_id = lead.id
                ego.blinker = "left"
                ego.mode_time = 0.0
                print(f"[Autopilot] Overtaking {lead.id} ({dist:.0f}m ahead)")
            elif lead is not None and lead.id != "obstacle" and dist < 16.0:
                ego.cruise = max(lead.speed, 7.0)

        elif ego.mode == "OVERTAKE":
            ego.cruise = 18.5
            ego.blinker = "left"
            target = next((c for c in self.cars if c.id == ego.pass_id), None)
            # Small gap means we are already in front of the car we are passing.
            gap_ahead = PERIMETER if target is None else fwd_m(target.t, ego.t)
            in_left = abs(ego.lane - LANE_LEFT) < 0.8
            left_lead, left_dist = self.closest_ahead(ego, LANE_LEFT, 16.0)
            left_blocked = left_lead is not None and left_dist < 12.0 and left_lead.speed < ego.cruise - 0.5
            if in_left and 8.0 < gap_ahead < 35.0 and self.lane_clear(ego, LANE_RIGHT, back_m=6.0, fwd_m_lim=12.0):
                ego.mode = "MERGE_RIGHT"
                ego.blinker = "right"
                ego.mode_time = 0.0
                print("[Autopilot] Passed. Merging right.")
            elif ego.mode_time > 5.0 and gap_ahead > 40.0 and left_blocked:
                ego.mode = "MERGE_RIGHT"
                ego.pass_id = None
                ego.blinker = "right"
                ego.mode_time = 0.0
                print("[Autopilot] Left lane busy, returning behind the slower car.")

        elif ego.mode == "MERGE_RIGHT":
            ego.cruise = 16.0
            ego.blinker = "right"
            if abs(ego.lane - LANE_RIGHT) < 0.25:
                ego.mode = "LANE_KEEP"
                ego.blinker = ""
                ego.pass_id = None
                ego.mode_time = 0.0

        light_hold = (
            self.signal_enabled
            and self.signal_state != "green"
            and self.dist_to_signal(ego.t) < 48.0
        )
        crossing_hold = self.peds_on_road() and self.dist_to_cross(ego.t) < 32.0
        if (light_hold or crossing_hold) and ego.mode == "OVERTAKE":
            ego.mode = "LANE_KEEP"
            ego.blinker = ""
            ego.pass_id = None
            ego.mode_time = 0.0
        if light_hold or crossing_hold:
            target_lane = LANE_LEFT if abs(ego.lane - LANE_LEFT) <= abs(ego.lane - LANE_RIGHT) else LANE_RIGHT
        else:
            target_lane = LANE_LEFT if ego.mode == "OVERTAKE" else LANE_RIGHT
        ego.lane = lerp(ego.lane, target_lane, min(1.0, 2.8 * dt))
        ego.speed = lerp(ego.speed, ego.cruise, min(1.0, 1.4 * dt))

        # Only brake when two cars are actually about to overlap.
        near, near_dist = self.closest_ahead(ego, ego.lane, 8.0)
        if near is not None and near_dist < 6.0 and abs(ego.lane - near.lane) < 0.7:
            ego.speed = min(ego.speed, max(near.speed - 0.4, 4.0))
        self.apply_signal(ego)
        self.apply_obstacle(ego)
        self.apply_crossing(ego)

    def step_npcs(self, dt: float) -> None:
        for car in self.cars:
            if car.ego or car.id == "obstacle":
                continue
            self._update_obstacle_pass(car)
            lane_target = self._obstacle_lane_target(car)
            if abs(car.lane - lane_target) > 0.02:
                car.lane = lerp(car.lane, lane_target, min(1.0, 2.4 * dt))
            lead, dist = self.closest_ahead(car, car.lane, 22.0)
            cruise = car.cruise
            passing = car.id in self.obstacle_passers
            if lead is not None and dist < 16.0 and not (passing and lead.id == "obstacle"):
                cruise = min(cruise, max(lead.speed - 0.5, 0.0))
            car.speed = lerp(car.speed, max(cruise, 5.5), min(1.0, 1.4 * dt))
            self.apply_signal(car)
            self.apply_obstacle(car)
            self.apply_crossing(car)

    def integrate(self, dt: float) -> None:
        for car in self.cars:
            if car.id == "obstacle":
                car.speed = 0.0
                car.t = OBSTACLE_S
                car.lane = LANE_RIGHT
                continue
            car.t = (car.t + car.speed * dt) % PERIMETER
        lateral_rate = (self.ego.lane - self.ego.prev_lane) / max(dt, 1e-4)
        self.ego.prev_lane = self.ego.lane
        _, _, tx, tz, _, _ = track_frame(self.ego.t)
        _, _, tx2, tz2, _, _ = track_frame(self.ego.t + 8.0)
        curve = math.degrees(math.asin(max(-1.0, min(1.0, tx * tz2 - tz * tx2)))) * 3.5
        self.ego.steer_deg = max(-180.0, min(180.0, curve + lateral_rate * 40.0))

    def path_preview(self) -> list[list[float]]:
        pts = []
        ego = self.ego
        target_lane = LANE_LEFT if ego.mode == "OVERTAKE" else LANE_RIGHT
        for i in range(28):
            t = ego.t + (i + 1) * 3.0
            blend = min(1.0, i / 10.0)
            lane = lerp(ego.lane, target_lane, blend)
            pos, _ = track_pose(t, lane)
            pos[1] = 0.08
            pts.append([round(v, 3) for v in pos])
        return pts

    def dist_to_signal(self, s: float) -> float:
        return fwd_m(s, SIGNAL_S)

    def step_signal(self, dt: float) -> None:
        if not self.signal_enabled:
            self.signal_state = "off"
            return
        self.signal_timer += dt
        if self.signal_state == "green" and self.signal_timer >= SIGNAL_GREEN:
            self.signal_state = "yellow"
            self.signal_timer = 0.0
        elif self.signal_state == "yellow" and self.signal_timer >= SIGNAL_YELLOW:
            self.signal_state = "red"
            self.signal_timer = 0.0
        elif self.signal_state == "red" and self.signal_timer >= SIGNAL_RED:
            self.signal_state = "green"
            self.signal_timer = 0.0

    def queue_lead(self, car: Car, distance: float) -> tuple[Car | None, float]:
        lead = None
        lead_d = 1e9
        for other in self.others(car):
            if abs(other.lane - car.lane) > 1.35:
                continue
            ahead = fwd_m(car.t, other.t)
            # Only a vehicle still waiting on this side of the line.
            if 0.25 < ahead < lead_d and ahead < distance - 0.5:
                lead, lead_d = other, ahead
        return lead, lead_d

    def apply_signal(self, car: Car) -> None:
        if not self.signal_enabled or self.signal_state == "green":
            return
        distance = self.dist_to_signal(car.t)
        if distance > 55.0:
            return
        lead, lead_d = self.queue_lead(car, distance)
        # First car in the lane stops short of the line. If it is already
        # close when the light turns yellow, it clears instead of stopping on the line.
        if lead is None:
            if self.signal_state == "yellow" and distance < 14.0:
                return
            self._hold_short(car, distance, 9.0)
            return
        # Everyone else stops a car-length behind the vehicle in front.
        if lead_d < 8.0:
            car.speed = 0.0 if lead.speed < 0.8 else min(car.speed, max(lead.speed - 0.4, 0.0))
            if lead_d < 6.8:
                car.speed = 0.0
            return
        approach = min((lead_d - 8.0) * 0.5, max(lead.speed, 0.0) + 1.2)
        car.speed = min(car.speed, max(0.0, approach))

    def _hold_short(self, car: Car, distance: float, hold_at: float) -> None:
        if distance <= hold_at:
            car.speed = 0.0
            return
        car.speed = min(car.speed, (distance - hold_at) * 0.45)

    def _set_obstacle(self, enabled: bool) -> None:
        self.cars = [car for car in self.cars if car.id != "obstacle"]
        if self.ego.pass_id == "obstacle":
            self.ego.mode = "LANE_KEEP"
            self.ego.blinker = ""
            self.ego.pass_id = None
            self.ego.mode_time = 0.0
        self.obstacle_passers.clear()
        if not enabled:
            return
        stopped = Car("obstacle", "van", OBSTACLE_S, LANE_RIGHT, 0.0)
        stopped.cruise = 0.0
        self.cars.append(stopped)

    def peds_on_road(self) -> bool:
        return self.pedestrian_enabled and any(ped.on_road for ped in self.pedestrians)

    def dist_to_cross(self, s: float) -> float:
        return fwd_m(s, CROSS_S)

    def step_pedestrians(self, dt: float) -> None:
        if not self.pedestrian_enabled:
            return
        red = self.signal_enabled and self.signal_state == "red"
        for ped in self.pedestrians:
            if not ped.walking:
                ped.on_road = False
                # They wait on the sidewalk until the light is red.
                if red and self.signal_timer >= ped.delay:
                    ped.walking = True
                continue
            ped.x += ped.direction * 1.55 * dt
            ped.on_road = PED_ROAD_MIN < ped.x < PED_ROAD_MAX
            if ped.direction < 0.0 and ped.x <= PED_INNER_X:
                ped.x = PED_INNER_X
                ped.direction = 1.0
                ped.walking = False
                ped.on_road = False
            elif ped.direction > 0.0 and ped.x >= PED_OUTER_X:
                ped.x = PED_OUTER_X
                ped.direction = -1.0
                ped.walking = False
                ped.on_road = False

    def _queue_stop(self, car: Car, distance: float, hold_at: float) -> None:
        lead, lead_d = self.queue_lead(car, distance)
        if lead is None or lead.id == "obstacle":
            self._hold_short(car, distance, hold_at)
            return
        if lead_d < hold_at:
            car.speed = 0.0 if lead.speed < 0.8 else min(car.speed, max(lead.speed - 0.4, 0.0))
            if lead_d < hold_at - 1.2:
                car.speed = 0.0
            return
        approach = min((lead_d - hold_at) * 0.5, max(lead.speed, 0.0) + 1.2)
        car.speed = min(car.speed, max(0.0, approach))

    def _update_obstacle_pass(self, car: Car) -> None:
        if not self.obstacle_enabled or abs(car.home_lane - LANE_RIGHT) > 0.4:
            self.obstacle_passers.discard(car.id)
            return
        gap_past = fwd_m(OBSTACLE_S, car.t)
        if car.id in self.obstacle_passers:
            if 11.0 < gap_past < 60.0 and abs(car.lane - LANE_RIGHT) < 0.35:
                self.obstacle_passers.discard(car.id)
            return
        # Only the car directly behind the barrier starts. The next one
        # goes after that car has moved into the left lane.
        lead, _dist = self.closest_ahead(car, LANE_RIGHT, 26.0)
        if lead is not None and lead.id == "obstacle" and self.lane_clear(car, LANE_LEFT, back_m=7.0, fwd_m_lim=16.0):
            self.obstacle_passers.add(car.id)

    def _obstacle_lane_target(self, car: Car) -> float:
        if car.id not in self.obstacle_passers:
            return car.home_lane
        gap_past = fwd_m(OBSTACLE_S, car.t)
        if 9.0 < gap_past < 70.0:
            return car.home_lane
        return LANE_LEFT

    def apply_obstacle(self, car: Car) -> None:
        if not self.obstacle_enabled or car.id == "obstacle":
            return
        if car.id in self.obstacle_passers:
            return
        if car.ego and car.mode == "OVERTAKE":
            return
        if abs(car.lane - LANE_RIGHT) > 1.35:
            return
        distance = fwd_m(car.t, OBSTACLE_S)
        if distance > 42.0:
            return
        self._queue_stop(car, distance, 8.0)

    def apply_crossing(self, car: Car) -> None:
        if not self.peds_on_road():
            return
        distance = self.dist_to_cross(car.t)
        if distance > 36.0:
            return
        self._queue_stop(car, distance, 8.0)

    def update_lane_view(self, dt: float) -> None:
        self._lane_timer += dt
        if self._lane_timer < 0.2:
            return
        self._lane_timer = 0.0
        offset = (LANE_RIGHT - self.ego.lane) * 22.0
        curve = max(-40.0, min(40.0, self.ego.steer_deg * 0.25))
        frame = generate_test_frame(curvature=curve, car_offset=offset, obstacle=False)
        small = cv2.resize(frame, (160, 90), interpolation=cv2.INTER_AREA)
        ok, buf = cv2.imencode(".jpg", small, [int(cv2.IMWRITE_JPEG_QUALITY), 55])
        if ok:
            self.lane_jpeg = base64.b64encode(buf.tobytes()).decode("ascii")

    def _obstacle_packet(self) -> dict:
        pos, look = track_pose(OBSTACLE_S, LANE_RIGHT)
        return {
            "enabled": self.obstacle_enabled,
            "pos": [round(v, 4) for v in pos],
            "look": [round(v, 4) for v in look],
        }

    def broadcast(self) -> None:
        packet = {
            "player": self.ego.snapshot(),
            "npcs": [c.snapshot() for c in self.cars if not c.ego and c.id != "obstacle"],
            "path": self.path_preview(),
            "lane_jpeg": self.lane_jpeg,
            "signal": {"enabled": self.signal_enabled, "state": self.signal_state},
            "obstacle": self._obstacle_packet(),
            "pedestrians": {
                "enabled": self.pedestrian_enabled,
                "people": [ped.snapshot() for ped in self.pedestrians],
            },
            "timestamp": time.time(),
        }
        self.sock.sendto(json.dumps(packet).encode("utf-8"), (HOST, GODOT_PORT))

    def run(self) -> None:
        print("=== Autopilot server ===")
        print(f"UDP {LISTEN_PORT} -> Godot {GODOT_PORT}")
        print("This window keeps running after you stop Play in Godot.")
        print("Stop it here with Ctrl+C.")
        last = time.time()
        try:
            while True:
                now = time.time()
                dt = now - last
                if dt >= 1.0 / 60.0:
                    self.poll_godot()
                    self.step_signal(dt)
                    self.step_pedestrians(dt)
                    self.step_ego(dt)
                    self.step_npcs(dt)
                    self.integrate(dt)
                    self.update_lane_view(dt)
                    self.broadcast()
                    last = now
                else:
                    time.sleep(0.001)
        except KeyboardInterrupt:
            print("Shutting down simulation server...")
            self.sock.close()


if __name__ == "__main__":
    AutopilotWorld().run()

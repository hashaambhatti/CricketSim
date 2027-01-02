"""Python copy of the ball physics and rules in cricket-godot/batter_ai.gd.

One step = one ball. Action = [swing_angle, swing_power, swing_timing].
If you change a rule or constant in batter_ai.gd, change it here too.
"""
import math

import gymnasium as gym
import numpy as np

DT = 1.0 / 60.0
GRAVITY = 9.8
BALL_RADIUS = 0.072
PITCH_HALF_W, PITCH_HALF_L = 1.60, 10.60
PITCH_BOUNCE, PITCH_KEEP = 0.46, 0.87
OUT_BOUNCE, OUT_KEEP = 0.30, 0.84
AIR_DRAG, ROLL_DRAG = 0.22, 0.85
STUMP_HALF_WIDTH, STUMP_HEIGHT = 0.165, 0.76
STUMPS_X, STUMPS_Z = 0.0, -10.06
RELEASE_X, RELEASE_Z = 0.35, 8.85
CREASE_Z = -8.84
SWEET_X, SWEET_Y, SWEET_Z = 0.44 - 0.42, 0.62, -8.84 + 0.25
MAX_HIT_REACH = 0.4
SWING_START, SWING_END = 0.025, 0.055
MIN_TICK, MAX_TICK = 15, 45
MAX_STEPS, HIT_TIMEOUT = 900, 600
BOUNDARY = 55.0
# Catchers behind the batter: (x, z). Negative x is the off side.
FIELDERS = {"keeper": (0.0, -16.0), "slip 1": (-2.0, -16.0),
            "slip 2": (-3.8, -15.6), "gully": (-8.0, -14.0)}
CATCH_REACH = 1.0       # metres, sideways
CATCH_HEIGHT = (0.1, 2.4)
CATCH_CHANCE = 0.85     # the rest are dropped
BAT_WOBBLE = 0.06       # metres: nobody puts the bat exactly where they mean to
PLAYED_ON_CHANCE = 0.20  # inside edges that go onto the stumps


def clamp(v, lo, hi):
    return max(lo, min(hi, v))


def segment_distance(a, b, p):
    ab = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
    length_sq = ab[0] ** 2 + ab[1] ** 2 + ab[2] ** 2
    t = 0.0
    if length_sq > 1e-6:
        t = clamp(sum((p[i] - a[i]) * ab[i] for i in range(3)) / length_sq, 0.0, 1.0)
    return math.dist((a[0] + ab[0] * t, a[1] + ab[1] * t, a[2] + ab[2] * t), p)


class CricketEnv(gym.Env):
    def __init__(self):
        self.observation_space = gym.spaces.Dict(
            {"obs": gym.spaces.Box(-1.0, 1.0, (11,), np.float32)})  # as saved in timing_v1
        self.action_space = gym.spaces.Box(-1.0, 1.0, (3,), np.float32)

    # ---------- bowling ----------
    def reset(self, seed=None, options=None):
        super().reset(seed=seed)
        u = self.np_random.uniform
        x, y, z = RELEASE_X + u(-0.08, 0.08), u(2.03, 2.15), RELEASE_Z
        target_x, target_z = u(-0.26, 0.14), u(-7.2, 0.8)
        vz = -u(116.0, 134.0) / 3.6
        t = (target_z - z) / vz
        vx = (target_x - x) * vz / (CREASE_Z - z)
        vy = (BALL_RADIUS - y + 0.5 * GRAVITY * t * t) / max(t, 0.12)
        self.pos, self.vel = [x, y, z], [vx, vy, vz]
        self.bounced = False
        return self._obs(), {}

    def _obs(self):
        rx, ry, rz = self.pos[0] - SWEET_X, self.pos[1] - SWEET_Y, self.pos[2] - SWEET_Z
        vx, vy, vz = self.vel
        t_to_crease = clamp(rz / max(-vz, 1.0), -0.5, 2.0) if vz < -0.5 else 0.0
        return {"obs": np.array([
            clamp(rx / 3, -3, 3), clamp(ry / 3, -2, 3), clamp(rz / 20, -2, 2),
            clamp(vx / 20, -3, 3), clamp(vy / 20, -3, 3), clamp(vz / 40, -3, 3),
            0.0, 0.0, 0.0, 1.0, t_to_crease], np.float32)}

    # ---------- one whole ball ----------
    def step(self, action):
        angle, power, timing = (clamp(float(a), -1.0, 1.0) for a in action)
        swing_tick = round(MIN_TICK + (timing + 1) / 2 * (MAX_TICK - MIN_TICK))
        info = {"contact": None, "runs": 0, "bowled": False, "caught": False}
        reward, swing_time = 0.0, None

        for tick in range(1, MAX_STEPS + 1):
            prev = self._move(hit=False)

            if tick == swing_tick:
                swing_time = 0.0
            if swing_time is not None:
                swing_time += DT
                if SWING_START <= swing_time <= SWING_END:
                    sweet = (SWEET_X, clamp(self.pos[1], 0.2, 1.8), SWEET_Z)
                    dist = segment_distance(prev, self.pos, sweet)
                    if dist <= MAX_HIT_REACH:
                        reward += self._bat_contact(dist, angle, power, info)
                        if info["bowled"]:  # inside edge onto the stumps
                            return self._finish(-3.5, info)
                        runs = self._after_hit(tick, info)
                        # a catch cancels the reward for touching the ball
                        reward = -3.5 if info["caught"] else reward + runs
                        return self._finish(reward, info)
                elif swing_time > SWING_END:
                    swing_time = None
                    reward -= 0.04

            if prev[2] >= STUMPS_Z > self.pos[2]:
                f = (prev[2] - STUMPS_Z) / max(prev[2] - self.pos[2], 1e-4)
                x = prev[0] + (self.pos[0] - prev[0]) * f
                y = prev[1] + (self.pos[1] - prev[1]) * f
                if abs(x - STUMPS_X) <= STUMP_HALF_WIDTH and 0 <= y <= STUMP_HEIGHT:
                    info["bowled"] = True
                    return self._finish(reward - 3.5, info)

            if self.pos[2] < STUMPS_Z - 3.6 or tick >= MAX_STEPS:
                return self._finish(reward - 0.25, info)

    def _finish(self, reward, info):
        return self._obs(), float(reward), True, False, info

    def _move(self, hit):
        """Advance the ball by one tick and return where it was before."""
        prev = list(self.pos)
        p, v = self.pos, self.vel
        if not hit:
            v[1] -= GRAVITY * DT
        elif p[1] > BALL_RADIUS + 0.004 or v[1] > 0:
            f = max(0.0, 1.0 - AIR_DRAG * DT)
            v[0], v[1], v[2] = v[0] * f, v[1] * f - GRAVITY * DT, v[2] * f
        else:
            f = max(0.0, 1.0 - ROLL_DRAG * DT)
            v[0], v[1], v[2] = v[0] * f, 0.0, v[2] * f
        for i in range(3):
            p[i] += v[i] * DT

        if p[1] <= BALL_RADIUS and v[1] < 0:
            frac = clamp((prev[1] - BALL_RADIUS) / max(prev[1] - p[1], 1e-4), 0.0, 1.0)
            x = prev[0] + (p[0] - prev[0]) * frac
            z = prev[2] + (p[2] - prev[2]) * frac
            p[0], p[1], p[2] = x, BALL_RADIUS, z
            bounce = None
            if not hit:
                if not self.bounced and abs(x) <= PITCH_HALF_W and abs(z) <= PITCH_HALF_L:
                    bounce = (PITCH_BOUNCE, PITCH_KEEP)
                    self.bounced = True
                else:
                    bounce = (OUT_BOUNCE, OUT_KEEP)
            else:
                self.bounced_after_hit = True
                if abs(v[1]) > 1.2:
                    bounce = (OUT_BOUNCE, OUT_KEEP)
                else:
                    v[1] = 0.0
            if bounce:
                v[1] = abs(v[1]) * bounce[0]
                v[0] *= bounce[1]
                v[2] *= bounce[1]
            for i in range(3):
                p[i] += v[i] * DT * (1.0 - frac)
        return prev

    def _bat_contact(self, dist, angle, power, info):
        strength = (power + 1) * 0.5
        quality = clamp(1.0 - dist / MAX_HIT_REACH * 0.65, 0.30, 1.0)
        speed = (11.0 + 22.5 * strength) * quality
        elevation = math.radians((6.0 + 28.0 * strength) * (0.70 + 0.30 * quality))
        yaw = -angle * 1.15
        flat = math.cos(elevation) * speed
        self.vel = [math.sin(yaw) * flat, math.sin(elevation) * speed, math.cos(yaw) * flat]
        self.pos[1] = max(self.pos[1], 0.20)

        bat_x = SWEET_X - angle * 0.15 + self.np_random.normal(0.0, BAT_WOBBLE)
        gap = self.pos[0] - bat_x
        if abs(gap) <= 0.12:
            info["contact"] = "middled"
            return 0.35 + 0.45 * quality

        # Mishit: direction and pace are luck, not something the batter picks.
        side = 1.0 if gap > 0 else -1.0
        u = self.np_random.uniform
        if self.pos[1] > 1.1:
            info["contact"], speed, wide = "glove", u(4.0, 10.0), u(0, 60)
            lift = u(0.4, 0.9)
        else:
            info["contact"], speed, wide = "edged", u(8.0, 24.0), u(0, 65)
            lift = u(0.05, 0.45)
        wide = math.radians(wide)
        self.vel = [side * math.sin(wide) * speed, lift * speed, -math.cos(wide) * speed]
        if side > 0 and info["contact"] == "edged" and u() < PLAYED_ON_CHANCE:
            info["bowled"] = True
        return 0.0  # no bonus for a mishit

    def _after_hit(self, contact_tick, info):
        self.bounced_after_hit = False
        furthest = 0.0
        tried = set()
        for n in range(1, HIT_TIMEOUT + 1):
            self._move(hit=True)
            if not self.bounced_after_hit:
                for name, (fx, fz) in FIELDERS.items():
                    if (name not in tried
                            and CATCH_HEIGHT[0] <= self.pos[1] <= CATCH_HEIGHT[1]
                            and math.hypot(self.pos[0] - fx, self.pos[2] - fz) <= CATCH_REACH):
                        tried.add(name)
                        if self.np_random.uniform() < CATCH_CHANCE:
                            info["caught"] = True
                            return 0
            distance = math.hypot(self.pos[0], self.pos[2])
            furthest = max(furthest, distance)
            if distance >= BOUNDARY:
                info["runs"] = 4 if self.bounced_after_hit else 6
                return info["runs"]
            stopped = (n > 35 and math.hypot(self.vel[0], self.vel[2]) < 1.3
                       and self.pos[1] <= BALL_RADIUS + 0.02)
            if stopped or contact_tick + n >= MAX_STEPS:
                break
        info["runs"] = 3 if furthest >= 38 else 2 if furthest >= 22 else 1 if furthest >= 10 else 0
        return info["runs"]

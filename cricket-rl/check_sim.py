"""Plays timing_v1 in the Python sim so the numbers can be compared with Godot."""
import time

from stable_baselines3 import PPO

from cricket_env import CricketEnv

BALLS = 2000
env = CricketEnv()
model = PPO.load("timing_v1", device="cpu")

for name in ("trained", "random"):
    env.action_space.seed(0)
    obs, _ = env.reset(seed=0)
    middled = edged = glove = bowled = caught = runs = 0
    start = time.time()
    for _ in range(BALLS):
        if name == "trained":
            action = model.predict(obs, deterministic=True)[0]
        else:
            action = env.action_space.sample()
        _, _, _, _, info = env.step(action)
        middled += info["contact"] == "middled"
        edged += info["contact"] == "edged"
        glove += info["contact"] == "glove"
        bowled += info["bowled"]
        runs += info["runs"]
        caught += info["caught"]
        obs, _ = env.reset()
    n = BALLS / 100
    print(f"{name:8s} contact {(middled + edged + glove) / n:.1f}%  "
          f"bowled {bowled / n:.1f}%  caught {caught / n:.1f}%  strike rate {runs / n:.1f}")
    print(f"         middled {middled / n:.1f}%  edged {edged / n:.1f}%  "
          f"glove {glove / n:.1f}%  ({BALLS / (time.time() - start):.0f} balls/s)")

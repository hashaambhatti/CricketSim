"""Train a new batter in the Python sim with scaled observations. Saves sim_v3.zip."""
import time

from stable_baselines3 import PPO
from stable_baselines3.common.callbacks import BaseCallback
from stable_baselines3.common.vec_env import DummyVecEnv, VecNormalize

from cricket_env import CricketEnv

BALLS = 500_000
REPORT_EVERY = 25_000


class Report(BaseCallback):
    def _on_training_start(self):
        self.start = time.time()
        self.total = 0
        self._clear()

    def _clear(self):
        self.n = self.middled = self.edged = self.caught = self.bowled = self.runs = 0

    def _on_step(self):
        for info in self.locals["infos"]:
            self.total += 1
            self.n += 1
            self.middled += info["contact"] == "middled"
            self.edged += info["contact"] == "edged"
            self.caught += info["caught"]
            self.bowled += info["bowled"]
            self.runs += info["runs"]
        if self.n >= REPORT_EVERY:
            p = self.n / 100
            print(f"balls {self.total:>7,}  middled {self.middled / p:5.1f}%  "
                  f"edged {self.edged / p:5.1f}%  caught {self.caught / p:5.1f}%  "
                  f"bowled {self.bowled / p:4.1f}%  SR {self.runs / p:6.1f}  "
                  f"({self.total / (time.time() - self.start):.0f} balls/s)")
            self._clear()
        return True


env = DummyVecEnv([CricketEnv for _ in range(8)])
env.seed(1)
# Rescale every observation so small differences (like the ball's line) are visible.
env = VecNormalize(env, norm_obs=True, norm_reward=False)
model = PPO("MultiInputPolicy", env, device="cpu", n_steps=512, batch_size=256,
            ent_coef=0.005, seed=1, verbose=0)

try:
    model.learn(total_timesteps=BALLS, callback=Report())
except KeyboardInterrupt:
    print("Stopped early")
model.save("sim_v3")
env.save("sim_v3_norm.pkl")
print("Saved sim_v3.zip. Testing on 5000 balls...")

test = CricketEnv()
obs, _ = test.reset(seed=123)
middled = edged = caught = bowled = runs = 0
for _ in range(5000):
    _, _, _, _, info = test.step(model.predict(env.normalize_obs(obs), deterministic=True)[0])
    middled += info["contact"] == "middled"
    edged += info["contact"] == "edged"
    caught += info["caught"]
    bowled += info["bowled"]
    runs += info["runs"]
    obs, _ = test.reset()
print(f"FINAL  middled {middled / 50:.1f}%  edged {edged / 50:.1f}%  "
      f"caught {caught / 50:.1f}%  bowled {bowled / 50:.1f}%  strike rate {runs / 50:.1f}")
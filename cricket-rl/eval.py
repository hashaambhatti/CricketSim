import numpy as np
from godot_rl.wrappers.stable_baselines_wrapper import StableBaselinesGodotEnv
from stable_baselines3 import PPO
from stable_baselines3.common.vec_env import VecEnvWrapper
from one_decision import OneDecisionPerBall

BALLS = 500


class Stats(VecEnvWrapper):
    def clear(self):
        self.balls = self.contacts = self.bowled = self.runs = 0
        self.hit = False

    def reset(self):
        return self.venv.reset()

    def step_async(self, actions):
        self.a = actions

    def step_wait(self):
        obs, rew, done, info = self.venv.step(self.a)
        r = float(rew[0])
        if done[0]:
            self.balls += 1
            if r <= -3.0:
                self.bowled += 1
            elif self.hit:
                self.contacts += 1
                self.runs += round(r)
            self.hit = False
        elif r >= 0.25:
            self.hit = True
        return obs, rew, done, info


stats = Stats(StableBaselinesGodotEnv(env_path=None, port=11008))
stats.clear()
env = OneDecisionPerBall(stats)
model = PPO.load("timing_v1")

print("Press F5 in Godot")
obs = env.reset()
for name in ("trained", "random"):
    stats.clear()
    while stats.balls < BALLS:
        if name == "trained":
            action = model.predict(obs, deterministic=True)[0]
        else:
            action = np.random.uniform(-1, 1, (1, 3)).astype(np.float32)
        obs = env.step(action)[0]
    n = stats.balls
    print(f"{name:8s} contact {100*stats.contacts/n:.1f}%  "
          f"bowled {100*stats.bowled/n:.1f}%  strike rate {100*stats.runs/n:.1f}")
env.close()
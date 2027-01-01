import numpy as np
from stable_baselines3.common.vec_env import VecEnvWrapper

MIN_TICK, MAX_TICK = 15, 45
WAIT = np.array([[0.0, 0.0, -1.0]], dtype=np.float32)


class OneDecisionPerBall(VecEnvWrapper):
    def reset(self):
        return self._wait_for_release(self.venv.reset())

    def _wait_for_release(self, obs):
        while obs["obs"][0][9] < 0.5:  # value 9 = ball released
            obs = self.venv.step(WAIT)[0]
        return obs

    def step_async(self, actions):
        self.actions = actions

    def step_wait(self):
        angle, power, timing = self.actions[0]
        swing_tick = round(MIN_TICK + (timing + 1) / 2 * (MAX_TICK - MIN_TICK))
        total, tick, done = 0.0, 0, False

        while not done:  # play out the whole ball
            tick += 1
            trigger = 1.0 if tick >= swing_tick else -1.0
            action = np.array([[angle, power, trigger]], dtype=np.float32)
            _, rewards, dones, infos = self.venv.step(action)
            total += float(rewards[0])
            done = bool(dones[0])

        obs = self._wait_for_release(self.venv.step(WAIT)[0])  # next ball
        return obs, np.array([total], dtype=np.float32), dones, infos
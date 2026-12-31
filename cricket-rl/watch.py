import argparse
from pathlib import Path
import torch
from godot_rl.wrappers.stable_baselines_wrapper import StableBaselinesGodotEnv
from stable_baselines3 import PPO


def _print_summary(balls: int, contacts: int, outs: int, dots: int, fours: int, sixes: int, runs: int) -> None:
    if balls == 0:
        return
    contact_pct = (contacts / balls) * 100.0
    bowled_pct = (outs / balls) * 100.0
    sr = (runs / balls) * 100.0
    c_flag = "PASS" if contact_pct >= 65.0 else "WORK"
    b_flag = "PASS" if bowled_pct <= 15.0 else "WORK"
    s_flag = "PASS" if sr >= 80.0 else "WORK"
    print(
        f"[Eval {balls:3d} balls] {runs}/{outs} (SR {sr:5.1f} [{s_flag}]) | "
        f"Contact {contact_pct:5.1f}% [{c_flag}] | Bowled {bowled_pct:4.1f}% [{b_flag}] | "
        f"Dots {dots} | 4s {fours} | 6s {sixes}"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Watch trained Cricket RL Batter & track Phase 1 exit targets")
    parser.add_argument("--model-name", type=str, default="batter_phase1_ppo", help="Model filename (no .zip)")
    parser.add_argument("--speedup", type=int, default=1, help="Playback speed (1 = real time)")
    parser.add_argument("--port", type=int, default=11008, help="TCP port for Godot Sync node")
    parser.add_argument("--eval-balls", type=int, default=0, help="Stop & report after N balls (0 = continuous)")
    parser.add_argument("--device", type=str, default="auto", help="auto | cuda | cpu")
    args = parser.parse_args()

    device = args.device
    if device == "auto":
        device = "cuda" if torch.cuda.is_available() else "cpu"

    model_path = Path(f"{args.model_name}.zip")
    if not model_path.exists():
        raise FileNotFoundError(f"Model not found: {model_path}. Run train.py first!")

    print("=" * 68)
    print(f"Loading {model_path} ({device}) | speedup={args.speedup}x | port={args.port}")
    print("Phase 1 exit targets: Contact >= 65% | Bowled <= 15% | SR >= 80")
    print("-> NOW switch to Godot and press PLAY (F5)!")
    print("=" * 68)

    env = StableBaselinesGodotEnv(
        env_path=None,
        show_window=True,
        speedup=args.speedup,
        action_repeat=1,
        port=args.port,
    )

    balls = contacts = outs = dots = fours = sixes = runs = 0
    ep_reward = 0.0
    ep_had_contact = False

    try:
        model = PPO.load(str(model_path), env=env, device=device)
        obs = env.reset()
        while True:
            action, _ = model.predict(obs, deterministic=True)
            obs, reward_arr, done_arr, _info = env.step(action)
            step_r = float(reward_arr[0])
            done = bool(done_arr[0])

            ep_reward += step_r
            if not done and step_r >= 0.25:
                ep_had_contact = True

            if done:
                balls += 1
                if step_r <= -3.0:
                    outs += 1
                elif ep_had_contact or ep_reward >= 0.20:
                    contacts += 1
                    scored = int(round(step_r)) if step_r >= 0.90 else 0
                    scored = max(0, min(6, scored))
                    runs += scored
                    if scored == 4:
                        fours += 1
                    elif scored == 6:
                        sixes += 1
                else:
                    dots += 1

                ep_reward = 0.0
                ep_had_contact = False

                if balls % 10 == 0 or (args.eval_balls > 0 and balls >= args.eval_balls):
                    _print_summary(balls, contacts, outs, dots, fours, sixes, runs)
                if args.eval_balls > 0 and balls >= args.eval_balls:
                    print("\nEvaluation complete.")
                    break
    except KeyboardInterrupt:
        print("\nStopped playback.")
    finally:
        if balls > 0:
            print("-" * 68)
            _print_summary(balls, contacts, outs, dots, fours, sixes, runs)
        env.close()


if __name__ == "__main__":
    main()

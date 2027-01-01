import argparse
from pathlib import Path
import torch
from godot_rl.wrappers.stable_baselines_wrapper import StableBaselinesGodotEnv
from stable_baselines3 import PPO
from stable_baselines3.common.callbacks import CheckpointCallback
from stable_baselines3.common.vec_env import VecMonitor
from one_decision import OneDecisionPerBall

def main() -> None:
    parser = argparse.ArgumentParser(description="Train Phase 1 Cricket RL Batter (PPO)")
    parser.add_argument("--timesteps", type=int, default=200_000, help="Total training steps (default 200k)")
    parser.add_argument("--speedup", type=int, default=8, help="Godot physics speedup factor")
    parser.add_argument("--action-repeat", type=int, default=1, help="Frames per action")
    parser.add_argument("--port", type=int, default=11008, help="TCP port for Godot Sync node")
    parser.add_argument("--model-name", type=str, default="batter_phase1_ppo", help="Save filename (no .zip)")
    parser.add_argument("--resume", action="store_true", help="Resume training from saved model")
    parser.add_argument("--no-window", action="store_true", help="Hide window (for exported binaries)")
    parser.add_argument("--env-path", type=str, default=None, help="Optional exported Godot .exe path")
    parser.add_argument("--device", type=str, default="auto", help="auto | cuda | cpu")
    args = parser.parse_args()

    device = args.device
    if device == "auto":
        device = "cuda" if torch.cuda.is_available() else "cpu"

    log_dir = Path("./tb_logs")
    ckpt_dir = Path("./checkpoints")
    log_dir.mkdir(exist_ok=True)
    ckpt_dir.mkdir(exist_ok=True)
    save_path = Path(f"{args.model_name}.zip")

    print("=" * 64)
    print(f"Phase 1 v3 PPO Trainer | device={device} | timesteps={args.timesteps:,} | speedup={args.speedup}x")
    print(f"Listening for Godot RL Sync on TCP port {args.port}...")
    print("-> NOW switch to Godot and press PLAY (F5)!")
    print("   (Press Ctrl+C anytime to stop and save your checkpoint.)")
    print("=" * 64)

    env = StableBaselinesGodotEnv(
        env_path=args.env_path,
        show_window=not args.no_window,
        speedup=args.speedup,
        action_repeat=args.action_repeat,
        port=args.port,
    )
    env = VecMonitor(OneDecisionPerBall(env))
    model = None

    checkpoint_cb = CheckpointCallback(
        save_freq=50_000,
        save_path=str(ckpt_dir),
        name_prefix=args.model_name,
    )

    try:
        if args.resume and save_path.exists():
            print(f"Resuming from {save_path}...")
            model = PPO.load(str(save_path), env=env, device=device)
        else:
            model = PPO(
                "MultiInputPolicy",
                env,
                verbose=1,
                device=device,
                n_steps=256,
                batch_size=64,
                learning_rate=3e-4,
                ent_coef=0.02,
                tensorboard_log=str(log_dir),
            )

        model.learn(
            total_timesteps=args.timesteps,
            reset_num_timesteps=not args.resume,
            callback=checkpoint_cb,
        )
    except KeyboardInterrupt:
        print("\nTraining interrupted — saving current checkpoint...")
    finally:
        if model is not None:
            model.save(args.model_name)
            print(f"Saved model to {save_path.resolve()}")
        env.close()


if __name__ == "__main__":
    main()

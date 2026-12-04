import { useEffect, useState } from "react";
import {
  CloudSun,
  Droplets,
  Languages,
  LogIn,
  Map as MapIcon,
  MessageCircle,
  ShieldCheck,
} from "lucide-react";
import { Brand } from "@/components/ui";

// What the app does, step by step. Illustrations only; no figures are shown.
const STEPS = [
  {
    icon: MapIcon,
    title: "Map the field",
    text: "Officers draw each farm boundary on the map, and its area is measured precisely.",
  },
  {
    icon: CloudSun,
    title: "Read the sky",
    text: "Live weather and rain forecasts are fetched for the field's exact location.",
  },
  {
    icon: Droplets,
    title: "Balance the water",
    text: "An FAO-56 soil-water engine works out when the crop needs water and how much.",
  },
  {
    icon: MessageCircle,
    title: "Advise on WhatsApp",
    text: "Farmers get daily field advice, including fertilizer reminders, in their own language.",
  },
];

function Scene({ step }: { step: number }) {
  return (
    <svg className="login-scene" data-step={step} viewBox="0 0 320 220" aria-hidden="true">
      <rect className="scene-ground" x="10" y="10" width="300" height="200" rx="18" />
      <g className="scene-layer scene-map">
        {[60, 110, 160].map((y) => (
          <line key={y} x1="10" x2="310" y1={y} y2={y} className="scene-grid" />
        ))}
        {[80, 160, 240].map((x) => (
          <line key={x} y1="10" y2="210" x1={x} x2={x} className="scene-grid" />
        ))}
        <path className="scene-boundary" d="M62 150 L118 66 L228 58 L268 138 L172 176 Z" />
        {[
          [62, 150],
          [118, 66],
          [228, 58],
          [268, 138],
          [172, 176],
        ].map(([cx, cy], index) => (
          <circle
            key={index}
            className="scene-vertex"
            cx={cx}
            cy={cy}
            r="5"
            style={{ animationDelay: `${0.25 * index}s` }}
          />
        ))}
      </g>
      <g className="scene-layer scene-sky">
        <g className="scene-sun">
          <circle cx="112" cy="84" r="24" />
          {Array.from({ length: 8 }, (_, index) => (
            <line
              key={index}
              x1="112"
              y1="46"
              x2="112"
              y2="36"
              transform={`rotate(${index * 45} 112 84)`}
            />
          ))}
        </g>
        <path
          className="scene-cloud"
          d="M150 118 a26 26 0 0 1 50 -10 a20 20 0 0 1 34 18 a16 16 0 0 1 -4 32 h-76 a20 20 0 0 1 -4 -40 z"
        />
        {[164, 184, 204, 224].map((x, index) => (
          <line
            key={x}
            className="scene-rain"
            x1={x}
            y1="164"
            x2={x - 6}
            y2="180"
            style={{ animationDelay: `${0.2 * index}s` }}
          />
        ))}
      </g>
      <g className="scene-layer scene-water">
        <rect className="scene-soil" x="70" y="96" width="180" height="96" rx="10" />
        <rect className="scene-level" x="70" y="96" width="180" height="96" rx="10" />
        <path
          className="scene-plant"
          d="M160 96 V58 M160 74 C146 70 140 60 140 52 C152 54 160 62 160 74 M160 66 C172 60 178 50 178 44 C166 46 160 56 160 66"
        />
        <path className="scene-roots" d="M160 98 V140 M160 114 L142 132 M160 120 L178 138" />
      </g>
      <g className="scene-layer scene-chat">
        <rect className="scene-phone" x="110" y="24" width="100" height="174" rx="16" />
        <rect className="scene-bubble b1" x="122" y="52" width="70" height="26" rx="9" />
        <rect className="scene-bubble b2 own" x="128" y="88" width="70" height="26" rx="9" />
        <rect className="scene-bubble b3" x="122" y="124" width="76" height="34" rx="9" />
        <circle className="scene-typing" cx="134" cy="178" r="3" />
        <circle
          className="scene-typing"
          cx="144"
          cy="178"
          r="3"
          style={{ animationDelay: "0.15s" }}
        />
        <circle
          className="scene-typing"
          cx="154"
          cy="178"
          r="3"
          style={{ animationDelay: "0.3s" }}
        />
      </g>
    </svg>
  );
}

export function Login({ onSignIn }: { onSignIn: () => void }) {
  const [user, setUser] = useState("");
  const [pass, setPass] = useState("");
  const [error, setError] = useState("");
  const [step, setStep] = useState(0);
  const [paused, setPaused] = useState(false);

  useEffect(() => {
    if (paused || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const timer = window.setInterval(
      () => setStep((current) => (current + 1) % STEPS.length),
      4200,
    );
    return () => window.clearInterval(timer);
  }, [paused]);

  return (
    <div className="login-screen">
      <section
        className="login-intro"
        aria-labelledby="login-intro-title"
        onMouseEnter={() => setPaused(true)}
        onMouseLeave={() => setPaused(false)}
        onFocus={() => setPaused(true)}
        onBlur={() => setPaused(false)}
      >
        <Brand />
        <h2 id="login-intro-title">Smarter water and crop advice for every field in Pakistan</h2>
        <p className="login-lede">
          Khaak-Zar maps each farm, reads live weather and turns FAO-56 crop science into daily
          WhatsApp advice farmers can act on.
        </p>
        <div className="login-tour">
          <Scene step={step} />
          <ol className="login-steps">
            {STEPS.map(({ icon: Icon, title, text }, index) => (
              <li key={title}>
                <button
                  type="button"
                  className={index === step ? "active" : ""}
                  aria-pressed={index === step}
                  onClick={() => {
                    setStep(index);
                    setPaused(true);
                  }}
                >
                  <span className="login-step-icon">
                    <Icon size={17} />
                  </span>
                  <span>
                    <strong>{title}</strong>
                    <small>{text}</small>
                  </span>
                </button>
              </li>
            ))}
          </ol>
        </div>
        <ul className="login-chips">
          <li>
            <Languages size={14} /> Urdu · Roman Urdu · English
          </li>
          <li>
            <ShieldCheck size={14} /> Officer-reviewed advice
          </li>
          <li>
            <Droplets size={14} /> FAO-56 science
          </li>
        </ul>
      </section>
      <section className="login-panel">
        <form
          className="login-card"
          onSubmit={(event) => {
            event.preventDefault();
            if (user.trim().toLowerCase() === "admin" && pass === "admin") {
              setError("");
              onSignIn();
            } else {
              setError("Invalid username or password.");
            }
          }}
        >
          <span className="login-badge">
            <LogIn size={18} />
          </span>
          <h1>Welcome back</h1>
          <p className="login-sub">Sign in to the Agriculture Officer Workspace</p>
          <label>
            Username
            <input
              value={user}
              onChange={(e) => setUser(e.target.value)}
              autoComplete="username"
              autoFocus
            />
          </label>
          <label>
            Password
            <input
              type="password"
              value={pass}
              onChange={(e) => setPass(e.target.value)}
              autoComplete="current-password"
            />
          </label>
          <button className="button primary" type="submit">
            Sign in
          </button>
          {error && (
            <span className="login-error" role="alert">
              {error}
            </span>
          )}
          <div className="login-hint">
            Demo login — Username: <strong>admin</strong> &nbsp;·&nbsp; Password:{" "}
            <strong>admin</strong>
          </div>
        </form>
      </section>
    </div>
  );
}

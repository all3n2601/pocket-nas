import { Icon } from "../../art/Icon";

type Props = { username: string; origin: string; onSignOut: () => void };

export function ProfileHeader({ username, origin, onSignOut }: Props) {
  return (
    <section className="st-profile card" aria-label="Your account">
      <span className="st-avatar" aria-hidden="true">
        {username.slice(0, 1).toUpperCase()}
      </span>
      <div className="st-profile-copy">
        <h2>{username}</h2>
        <p className="muted small">Signed in at {origin}</p>
      </div>
      <button type="button" onClick={onSignOut}>
        <Icon name="logout" size={16} /> Sign out of Pocket NAS
      </button>
    </section>
  );
}

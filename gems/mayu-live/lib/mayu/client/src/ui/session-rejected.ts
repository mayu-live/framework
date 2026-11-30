import { REQUEST_ORIGIN_REJECTED } from "../protocol/constants";

// The server refused the session for good. Goes where the server said, or
// tells the user and offers a reload. Loaded only when that happens.
export default function showSessionRejected(
  code: string,
  location: string | null,
) {
  if (location) {
    window.location.replace(location);
    return;
  }

  const notice = document.createElement("div");
  notice.setAttribute("role", "alert");
  notice.style.cssText =
    "position:fixed;bottom:1rem;left:1rem;padding:1rem;background:white;color:black;border:1px solid;z-index:2147483647";
  notice.append(
    code === REQUEST_ORIGIN_REJECTED
      ? "The server rejected this connection. "
      : "Your session has expired. ",
  );
  const reload = document.createElement("button");
  reload.textContent = "Reload";
  reload.onclick = () => window.location.reload();
  notice.append(reload);
  document.body.append(notice);
}

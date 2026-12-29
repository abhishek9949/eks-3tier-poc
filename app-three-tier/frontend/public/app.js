const $ = (id) => document.getElementById(id);

function show(username) {
  $('login').hidden = Boolean(username);
  $('home').hidden = !username;
  $('who').textContent = username ?? '';
  document.title = username ? 'Signed in' : 'Sign in';
}

const api = (path, body) => fetch(`/api/${path}`, body === undefined ? {} : {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify(body),
});

$('login').addEventListener('submit', async (event) => {
  event.preventDefault();
  const button = event.target.querySelector('button');
  button.disabled = true;
  $('error').textContent = '';
  try {
    const res = await api('login', { username: $('username').value, password: $('password').value });
    const data = await res.json();
    if (res.ok) show(data.username);
    else $('error').textContent = data.error;
  } catch {
    $('error').textContent = 'The server is not reachable. Try again.';
  } finally {
    $('password').value = '';
    button.disabled = false;
  }
});

$('logout').addEventListener('click', async () => {
  await api('logout', {});
  show(null);
});

api('me').then(async (res) => show(res.ok ? (await res.json()).username : null)).catch(() => show(null));

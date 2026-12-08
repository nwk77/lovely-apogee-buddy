# Security

Please do not open a public issue for a security vulnerability.

Report suspected vulnerabilities privately through the repository owner's
GitHub security/contact channel. Include the affected macOS and Apogee Control
2 versions, a clear reproduction path, and a minimal proof of concept if one is
needed.

Apogee Buddy never exposes a network service. Its privileged interactions are
limited to local Core Audio APIs, launch-at-login registration, macOS keyboard
event access after the user enables it, and the local ApogeeGlue service on
`127.0.0.1`. Audio is never recorded or uploaded by the app.

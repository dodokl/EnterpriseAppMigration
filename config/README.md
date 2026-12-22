# Configuration template

`MigrationSettings.example.json` is currently a reference template only. No
script reads it automatically.

Tenant IDs, execution choices, and authorization switches are deliberately
passed to scripts as explicit command-line parameters so a configuration file
cannot silently enable destination writes.

Never add credentials, secrets, tokens, certificates, or private keys.

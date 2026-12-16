# Household web updates

The household branch builds and tests web/ only. No Docker tag is pushed.
The private client continues using the original login, two-step verification,
family invitations, Watch and the existing TV sign-in service. No schema change.

Before promoting a release on DigitalOcean, check the deployed Compose file,
CUE_IMAGE and /etc/cron.d/cue-update. The stock installer polls every five
minutes. Use a verified immutable image digest in CUE_IMAGE for controlled
updates. Record the prior digest and take a consistent backup of the config
volume with Cue stopped before any schema update. Keep secrets off GitHub.

Run a candidate on an isolated staging instance with its own config, host
and test accounts. Verify a new owner, a returning owner, two-step login,
a family member, invite links, TV pairing and playback. Check /api/version.
Only then promote the exact tested digest. For a compatible rollback restore
the previous digest and recreate just the cue service. If migrations changed
the schema, restore the matching backup to an isolated volume first.
Never share a writable config directory between releases or with Cue Public.

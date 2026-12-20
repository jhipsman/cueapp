# Household web updates

Household branch pushes check the web UI, frame reporting, Go API, network guard and smoothness.
Android changes also trigger the TV build and walkthrough. Only main may
publish the TV releases after both jobs pass. Development pushes do not move
the household Docker tags.
The private client continues using the original login, two-step verification,
family invitations, Watch and the existing TV sign-in service. No schema change.

Before promoting a release on DigitalOcean, check the deployed Compose file,
CUE_IMAGE and /etc/cron.d/cue-update. The stock installer polls every five
minutes. Use a verified immutable image digest in CUE_IMAGE for controlled
updates. Record the prior digest and take a consistent backup of the config
volume with Cue stopped before any schema update. Keep secrets off GitHub.

Check whether /config/update/app overrides the image binary. Review
docker/entrypoint.sh and CUE_SKIP_INSTALLED_UPDATE before rollback. Verify the
running version independently of the digest. The stock updater can remove
orphan containers, so isolate Cue Public in a different Compose project,
network and origin with independent storage and credentials.

Run a candidate on an isolated staging instance with its own config, host
and test accounts. Verify a new owner, a returning owner, two-step login,
a family member, invite links, TV pairing and playback. Check /api/version.
Only then promote the exact tested digest. For a compatible rollback restore
the previous digest and recreate just the cue service. If migrations changed
the schema, restore the matching backup to an isolated volume first.
Never share a writable config directory between releases or with Cue Public.

# Source and bitstream baselines

The `qshell-migration` branch includes the coherent circuit-d9 root publication implementation from `be0190548bb32b7f0348c977a9985ab03257ff37`. Its flake consumes canonical QShell and Coyote build tooling. The regional synchronized alternative remains separate.

The retained QShell/V80 circuit-d9 PDI has SHA-256:

```
bc898757af57eaf83e28f05564c824c9e6ed5fbe0acdf1a195563128a3010092
```

That image's captured hardware source is `y7si710sya4nxr04qkin94la19k8y9r4-helios-qshell-circuit-hw-src-d9`; its source counterpart is `be0190548bb32b7f0348c977a9985ab03257ff37`, and its parent QShell revision is `fdb099f2d698535f185e90bff98e7d7987f5d969`. Final setup/hold slack is +0.007/+0.011 ns, with no timing failures or routing errors. Hardware runtime qualification remains outstanding. Preserve its original artifact metadata and compatible shell.

Current source pins affect only future builds. Physical-profile metadata must describe the current source and selected shell, not reuse historical patch hashes or checkpoint identities. The U280 aggregate flow builds a matching static stage from source instead of attempting to import a historical checkpoint with mismatched identities. Existing importer verification is not relaxed.

No image built against an older stack qualifies the new combined dependency graph. Future timing, route/DRC, image-generation and runtime results must remain associated with their exact source snapshots.

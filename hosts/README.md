# Host names

Personal hosts use short, lowercase names.

## Naming rules

Choose by role, not architecture.

| Series        | Role                    | Naming rule                  | Names                         |
| ------------- | ----------------------- | ---------------------------- | ----------------------------- |
| Sky           | Personal work computers | Shades of sky blue           | `celeste`, `cerulean`         |
| Wind · GPU    | GPU compute nodes       | Regional winds               | `buran`, `sirocco`, `meltemi` |
| Wind · CPU    | CPU-only compute nodes  | Large-scale prevailing winds | `alize`                       |
| Cloud         | Small, always-on boards | Cloud names                  | `cirrus`, `stratus`, `nimbus` |
| Lake          | NAS / Storage nodes     | Lake names                   | `baikal`                      |
| Precipitation | Virtual machines        | Forms of precipitation       | `rain`, `snow`, `hail`        |

## Name assignments

These are the target names, not SSH aliases. Until a host is migrated, use the
`config.host.hostname` in its `default.nix` for builds and deployments.

| Series     | Machine        | Previous name | Assigned name | Memory aid                                      |
| ---------- | -------------- | ------------- | ------------- | ----------------------------------------------- |
| Sky        | MacBook Pro    | `yzx9-mbp`    | `celeste`     | Sky blue, for the main personal computer.       |
| Wind · GPU | OMEN MAX       | `yzx9-ws`     | `buran`       | The cold Siberian winter wind.                  |
| Wind · GPU | Legion Tower   | —             | `sirocco`     | The hot wind from the Sahara, opposite `buran`. |
| Cloud      | Raspberry Pi 5 | `yzx9-rpi5`   | `cirrus`      | High, wispy clouds.                             |
| Cloud      | NanoPi R6S     | `yzx9-r6s`    | `stratus`     | Low clouds in a uniform layer.                  |

Organization hosts keep their role-based names: `cvcd-gpu0`, `cvcd-gpu1` and
`cvcd-router0`.

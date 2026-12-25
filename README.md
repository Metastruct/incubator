# Share work in progress code and prototypes publicly
Non-developers may also contribute their code for testing or fun. They may be removed/renamed if they cause problems. Don't be afraid to contribute!

### NOTE
This repository is added to the game servers as an addon. Name a file `myfile.wip.lua` to prevent merging with the server.

Larger things go to `addons/<name>/` with their own `lua`, `materials` and so on. The servers merge these folders with the rest (`repos_automations/incubator.sh` in gserv), but only if there is an `addon.json` in the folder. A file must not exist in two places, the second one is left out.
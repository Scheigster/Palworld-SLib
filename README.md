# SLib

Bibliothèque commune pour les mods Lua 5.4 de Palworld sous UE4SS 4. **API 1.7**. Smart Utility utilise cette bibliothèque sur Palworld Steam Windows 1.1 (build 27199634).

## Installation

Installer une seule copie dans `Mods/NativeMods/UE4SS/Mods/SLib` à côté des mods consommateurs. Conserver le nom `SLib`. Le dossier contient `enabled.txt`, `Scripts/main.lua` et `Scripts/SLib/`. Le framework ne lance aucune boucle et ne modifie aucune sauvegarde au démarrage.

Depuis le dépôt, jeu fermé, lancer `pwsh -File .\Deploy-Mod.ps1`. Les options `-PalworldDir` et `-Link` permettent de changer la destination et de créer une jonction pour le développement. Le script ne distribue ni les outils ni les sources C++.

## Utilisation par un mod

Chaque mod charge les modules dans son propre état Lua. Ce préambule dans `Scripts/main.lua` fonctionne quel que soit l’ordre de démarrage.

```lua
local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
package.path = root .. "/../SLib/Scripts/?.lua;" .. package.path
local ok, version = pcall(require, "SLib.version")
if not ok or version.major ~= 1 then
    print("[Example] SLib 1.x required.\n")
    return
end
local ue = require("SLib.ue4ss_read")
local context = require("SLib.context")
```

| Module | Usage |
| --- | --- |
| `context` | `get_context()` retrouve l’hôte local, le pawn, les conteneurs et leurs identités. `menu_open(ctx)` et `culture()` lisent le jeu. |
| `ue4ss_read` | Lectures protégées, validité, adresses, coordonnées du curseur. `viewport(layout, pc)` donne la taille corrigée du DPI et `project(layout, pc, point, w, h)` écarte les points hors écran. |
| `widgets`, `style`, `color` | Construction UMG, boutons différés, `style.window(ui, width, height)` avec fond de secours, en-têtes, labels, conversion sRGB. `ui` fournit `tree`, `panel` et `pc`. Appeler `widgets.release(ui)` à la fermeture des boutons. |
| `pal_ui` | Depuis la version 1.1, reprend le dégradé et les titres de la Palbox et de l’équipe, les cartes, les portraits, les favoris et les titres d’équipement. `character_slot` crée un aperçu par espèce. Le mod appelant conserve les interactions et la validation des échanges. |
| `inventory_layout` | Recherche de la page du joueur, visibilité de l’équipement, Quick Stack, géométrie des cases et ancrage près du module. |
| `inventory` | Boutons liés aux cases natives, hooks de souris, validation du drag, canal de transfert et lecture de texture. Enregistrer un jeu de handlers par état Lua. Utiliser `checked_pair` pour relire les deux extrémités avant envoi. |
| `inventory_view` | [Monter une section, gérer les gestes et coordonner les mods](docs/INVENTORY.md). Un contrôleur par état Lua. |
| `spheres`, `sphere_stock` | Catalogue et lecteur optionnel de stock. `publish("Example.stock", ctx)` rend disponible le module `Example/Scripts/Example/stock.lua`. Il renvoie une fonction de lecture du total par type. `publish("Example.stock", nil)` retire la publication. |
| `darn_menu`, `hud_toast` | Import unique, enregistrement par nom de mod et restauration des réglages. `connect(root, log, name)` utilise le canal DarnToasts du mod et le HUD de secours. |

Appeler le moteur sur le GameThread. Différer les actions depuis les hooks puis relire le contexte avant chaque opération. Une lecture indisponible ne prouve jamais qu’une case est vide. Les mods échangent des chaînes, des compteurs et des booléens via [ModRef](https://docs.ue4ss.com/v4.0.0/lua-api/classes/mod.html). Les UObjects restent dans leur état Lua d’origine.

La version 1.7 conserve les appels de la version 1.6. Chaque état Lua peut lever son propre `set_busy` ou `block_resize` sans annuler les autres. Pour une nouvelle intégration, utiliser `inventory.session(owner, ctx)` ou la session fournie par `inventory_view`. La coordination suppose des appels successifs sur le GameThread. Le lecteur de stock choisit un seul total pour le joueur actif.

Pour reprendre le style d’un écran ouvert, renseigner `ui.screen`, `ui.team` et `ui.design` (largeur `width` et hauteur `height`), puis affecter `ui.head = pal_ui.party_head(ui)`. Appeler `party_backdrop(ui)` dans la Palbox et `party_header(ui, title)` sur les deux écrans. Les modèles renvoyés par `party_head` et `card_style` appartiennent à l’écran courant. Les relire à chaque ouverture et ne jamais conserver les widgets entre deux mondes.

Depuis la version 1.4, appeler `inventory_layout.watch_page(wake)` une fois au démarrage du mod. Différer le montage demandé par `wake(page)` au prochain `EngineTick`. Revérifier la session puis appeler `inventory_layout.find_page(ctx.pc, page)` pour valider cette seule page. Garder la recherche périodique sans second argument en secours, notamment si le jeu réaffiche un onglet sans le reconstruire.

En version 1.6, `inventory_layout.target(ui, matcher)` accepte un rôle ou une fonction `matcher(role)` pour étendre la zone de dépôt des cases compatibles. Le catalogue `spheres` reprend les puissances de capture de Palworld 1.1.

La version 1.5 accepte un second callback facultatif `watch_page(wake, setup)`. Le Blueprint appelle `setup(page)` une fois les cases liées, avant l’activation du curseur. Différer le montage visuel au prochain `ProcessEvent` pour profiter du premier rendu de Slate. Annuler le montage en attente de la même page et conserver les actions utilisateur sur le GameThread hors de ce callback. Si `Setup` manque, la création et `Construct` continuent de signaler la page à `wake`. Les boutons d’inventaire réutilisent les textures déjà en mémoire pendant le chargement natif de leurs icônes.

Depuis la version 1.3, `inventory.lift_slot(model, slot)` sélectionne la pile entière avec le curseur natif. Appeler cette fonction sur le GameThread après avoir revérifié la case et son contenu. Elle refuse une case vide ou un curseur déjà occupé pour éviter un transfert involontaire.

Depuis la version 1.2, `pal_ui.equipment_section(ui, ref, title, button)` ajoute une section à gauche de la case d’équipement `ref`. Fournir la page d’inventaire dans `ui.page`, son arbre dans `ui.tree` et un bouton déjà lié à son objet. La section reprend la structure de la ligne voisine et sa police. Le consommateur doit retirer le panneau renvoyé à la fermeture. Si la structure est inconnue, la fonction renvoie `nil` et le bouton reste disponible pour un affichage de secours.

## Développement hors jeu

Cloner `PalworldSLib` à côté des dépôts consommateurs ou définir `SLIB_ROOT` vers ce checkout. `native/palworld_1_0_5.hpp` conserve les contrôles stricts du build historique. Pour le build Steam 27199634, inclure `native/palworld_1_1.hpp` après validation des adresses natives du consommateur. Chaque module cible un seul build.

Le moteur d’essais en jeu (UEBridge, lecture de sauvegardes, archives et `Driver.menu_call`) ainsi que la procédure commune sont centralisés dans [`../PalworldMods/docs/LIVE_TESTS.md`](../PalworldMods/docs/LIVE_TESTS.md) (`PalworldMods/tools/live_test/`, package `palworld_live`).

Les tests nécessitent Python 3.12, pytest et lupa. `python -m pytest -q tests` utilise des états Lua isolés. Les builds des consommateurs épinglent la révision de SLib dans leur CI.

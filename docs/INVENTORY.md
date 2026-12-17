# Inventaire partagé avec SLib 1.7

Installer une seule copie de SLib. Vérifier `version.major == 1` et `version.minor >= 7` avant de charger cette API. Chaque mod exécute son propre Lua. Appeler le moteur et modifier les réservations sur le GameThread.

## Afficher une case

Cet exemple affiche en lecture seule un slot fourni par le mod. `read_slot(ctx)` renvoie un slot natif valide et une signature stable qui change avec le conteneur, le slot ou le contenu. `generation()` renvoie un jeton Lua déjà connu du mod, renouvelé à chaque changement de session ou de possession, et `nil` pendant les transitions. Les notifications de création ne doivent pas interroger le moteur pour calculer ce jeton.

```lua
local inventory = require("SLib.inventory")
local context = require("SLib.context")
local view = require("SLib.inventory_view")

local function attach(read_slot, generation)
    local panel = view.new({
        owner = "ExampleMod",
        rows = { 2 },
        read = function(ui)
            local slot, signature = read_slot(ui.ctx)
            if not slot or not signature then return nil, "Slot unavailable" end
            ui.state = { slot = slot }
            return signature
        end,
        draw = function(ui, row)
            local button = inventory.inventory_button(ui, function() return ui.state.slot end)
            view.cell(ui, { row = row, native = button, can_drag = false }, "Reserve")
        end,
    })

    local function refresh(page, setup)
        local ctx = context.get_context()
        if not ctx or not generation() then return panel.close() end
        if not setup and not ctx.pc.bShowMouseCursor then
            if page then return "pending" end
            return panel.close()
        end
        return panel.poll(ctx, false, refresh, page)
    end

    panel.watch(generation, refresh)
    return panel, refresh
end

return attach
```

- Créer le contrôleur une fois. Le mod garde sa boucle. Appeler `refresh()` périodiquement même sans notification et `panel.close()` au départ de la carte. Smart Utilities vérifie toutes les 900 ms hors inventaire, toutes les 150 ms une fois ouvert et saute une lecture complète quand `panel.idle()` suffit.
- `watch` donne priorité à `Setup` avant le premier rendu, même sans curseur. Il diffère le montage via `ProcessEvent` si disponible, sinon via `EngineTick`. Une réponse `"pending"` entraîne un seul nouvel essai. Passer un troisième argument `defer(fn, setup)` pour envelopper `view.defer` dans le gestionnaire d’erreurs du mod.
- `poll(ctx, busy, refresh, page, ...)` vérifie la page locale. Sans page candidate, il recherche l’onglet visible. Les arguments supplémentaires vont à `read(ui, ...)`. Retourner une nouvelle table `ui.state` à chaque lecture en conservant les snapshots précédents intacts. Une lecture indisponible masque les cases. Quick Stack suspend la vue, libère les lignes et annule les entrées.
- Les lignes 1 à 4 correspondent à `Head`, `Body`, `Shield`, `Glider`. Le premier mod qui réserve une ligne la garde jusqu’à sa libération. Les autres dessinent leurs lignes disponibles et réessaient au prochain poll. La géométrie de secours utilise la même réservation. Une section native hérite du transform du parent. Sur canvas de secours, seul le dessin est mis à l’échelle et la zone cliquable prend la taille mesurée.
- Si le bouton natif manque, le quatrième argument facultatif de `view.cell` est une fonction `fallback(ui, cell)`. Dessiner dans `cell.art` sur 92 × 92, attacher le bouton à `cell.outer` et renvoyer le bouton et son CanvasPanelSlot. `highlight(cell)` gère le focus, `changed(ui, cell)` demande un nouveau dessin, `mounted(ui, source)` permet le diagnostic. Les boutons créés par `SLib.widgets.button` avec le même `ui` sont désinscrits au démontage.

## Ajouter des interactions

Passer les callbacks utiles à `view.new`. L’installation utilise le jeu unique de hooks de `inventory.install_input` dans cet état. Appeler `panel.sample(pc)` à la cadence des entrées sur le GameThread. Relayer Échap à `panel.cancel_drag()` et, si nécessaire, le clic droit consommé par le jeu à `panel.right_click(ui)` sur le GameThread.

| Callback | Contrat du mod |
| --- | --- |
| `free(ui)` | Confirmer que le curseur natif permet l’action. Requis pour QuickEquip, le retrait et le drag sortant. |
| `click(ui, cell)`, `quick(ui, widget)` | Retourner une fonction à exécuter après le hook, ou `nil` pour ignorer. Vérifier de nouveau la liaison au slot. QuickEquip est réservé pour cette pression et restauré au relâchement, à la sortie ou à l’annulation. |
| `pickup(ui, widget)` | Retourner une table décrivant la source compatible. Son champ `matcher` contient un rôle ou un prédicat sur `cell.role` pour la marge de dépôt. SLib conserve le snapshot, le bouton et l’opération. |
| `drop(ui, role, drag)` | Valider le rôle et la source de `drag.snapshot`. Sans drag, vérifier le curseur natif. |
| `destination(ui, cell, snapshot, widget)` | Pour une case `can_drag`, figer la cible du drag sortant. Retourner une fonction de validation et d’envoi différée ou `nil`. |
| `cell.remove` | Fonction sans argument pour le clic droit sur une case occupée. |

Les callbacks de sélection ne doivent effectuer aucun transfert. Le mod décide de la compatibilité, de la quantité, du déplacement ou de l’échange et de la confirmation serveur. La vue annule les callbacks périmés et restaure les boutons. Un `ui` n’est utilisable que si `panel.current(ui)` et `panel.live(ui)` sont vrais.

## Coordonner et revérifier

La vue fournit `ui.session`. Hors vue, ouvrir une fois `local guard = inventory.session("ExampleMod.Storage", ctx)` avec un nom stable et distinct. Le contexte identifie le monde, le joueur, le conteneur d’équipe, le contrôleur, le pawn et la Palbox. Remplacer la session du même propriétaire invalide ses anciens callbacks. Appeler `guard:close()` à la fin, y compris en cas d’erreur.

```lua
local function send(guard, ctx, a, b, identify, request)
    if not guard:begin() then return false end
    local ok, err = pcall(function()
        local from, to = inventory.checked_pair(ctx, a, b, identify)
        request(from, to)
    end)
    guard:finish()
    return ok, err
end
```

Ici `request` est synchrone. Pour un transfert différé, conserver la réservation jusqu’au readback ou à l’annulation et vérifier le ticket et la session avant chaque callback. Reprendre le contexte et les deux slots vivants. Pour chaque extrémité, fournir `{slot=liveSlot, container=guid, index=i, count=n, id=expected}` avec les valeurs attendues figées au départ. `guid` vient de `context.guid`. `identify(itemId)` doit distinguer les instances dynamiques. Un slot vide exige `count=0`, `id=nil`, une quantité lue à zéro et `IsEmpty() == true`. Toute incohérence lève une erreur. Si le gestionnaire natif est accessible, il doit résoudre les deux mêmes objets. Vérifier les règles propres au mod avant l’envoi et les identités finales après celui-ci.

- `guard:gesture(true)` réserve une interaction, `guard:gesture(false)` l’annule. La vue le fait pour les pressions capturées, les départs de ses cases et les dépôts acceptés. Les mods peuvent observer le même départ du sac. Libérer le geste avant `begin()`.
- `guard:claim("Modifier")` et `guard:release("Modifier")` permettent de réserver un autre ancrage par son nom partagé. `guard:block_resize(true)` protège les conteneurs jusqu’à `false` ou `close()`. Vérifier `inventory.resize_blocked(ctx)` avant une réduction.
- Les appels 1.6 `set_busy(bool)` et `block_resize(bool)` restent globaux et indépendants par état Lua. Les lectures sans contexte agrègent tous les propriétaires. Les anciennes écritures ne signalent aucune fin de session automatique. Libérer explicitement chaque protection.
- Seules des valeurs scalaires passent par ModRef. Le registre repose sur des lectures et écritures successives sur le GameThread. Il ne garantit aucune exclusion atomique entre threads, ni la coopération des mods qui ignorent le protocole.
- `local withdraw = require("SLib.sphere_stock").publish("Example.stock", ctx)` publie un total incluant le sac. Le lecteur ne prend que le dernier fournisseur de cette session. Son retrait réactive le précédent. Pour une annulation différée, appeler `withdraw()` si disponible afin de retirer cette génération précise. La forme historique `publish("Example.stock", nil)` retire la publication courante du module dans son état Lua.

## Objets Unreal et registre de sauvegarde

`inventory.slot_referencer(existing)` crée ou réutilise un ObjectReferencer transitoire enraciné. Conserver un référent par durée de vie. Smart Utilities place les nouveaux slots du WeaponLoadout dans `ReferencedObjects`, vérifie chaque adresse et vide les références après évacuation confirmée ou rollback. Cette protection contre le GC Unreal ne déclare aucun GUID au gestionnaire de sauvegarde.

Dans Sphere Pouch au commit `9133555`, le parent autonome vide peut être créé sans désérialisation de sacoche. Le hook de chargement ne marque `equipmentId` que pour la première sacoche restaurée. Une perte ultérieure de l’inscription du parent fait échouer `su_owner_ready` avant `bindGrants`, même avec des objets encore valides. Une simulation de retrait du registre reproduit cet enchaînement. Elle ne démontre ni l’origine du retrait ni le moment où Palworld collecte les conteneurs. Le module natif propriétaire doit vérifier le cycle de collecte et la persistance du parent vide. SLib ne doit ni en déduire une place libre ni recréer un stockage manquant.

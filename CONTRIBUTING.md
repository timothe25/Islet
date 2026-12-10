# Contribuer à Islet

Merci de votre intérêt ! Islet est un petit projet : les contributions simples et ciblées sont les plus faciles à intégrer.

## Signaler un bug ou proposer une idée

Ouvrez une [issue](../../issues/new/choose) avec le modèle adapté. Pour un bug, indiquez votre version de macOS, votre modèle de Mac et les étapes pour le reproduire.

**Faille de sécurité** : n'ouvrez pas d'issue publique, suivez [SECURITY.md](SECURITY.md).

## Préparer l'environnement

```bash
xcode-select --install          # Command Line Tools (Xcode n'est pas requis)
./scripts/setup-signing.sh      # une fois : garde les autorisations macOS entre deux builds
./scripts/build.sh && open build/Islet.app
```

Pour itérer sur l'interface sans toucher à l'encoche :

```bash
swift run Islet --snapshot /tmp/shots   # rend chaque état de l'île en PNG
```

## Règles du projet

- **Sobriété** : pas de polling. Préférez les notifications système, les listeners et Core Animation. Vérifiez qu'Islet reste à ~0 % de CPU au repos (`ps -o %cpu -p $(pgrep -x Islet)`).
- **Confidentialité** : aucune donnée ne quitte le Mac. Toute nouvelle permission ou connexion réseau doit être justifiée et documentée dans `SECURITY.md`.
- **Scripts** : jamais de chaîne utilisateur insérée dans un AppleScript. Passez les valeurs en paramètres d'Apple Event (voir `MessagesSender`).
- **Couleurs** : dans l'île ouverte, utilisez les couleurs sémantiques (`.primary`, `theme.uiAccent`…) pour que les thèmes clair et sombre fonctionnent. L'île fermée reste toujours noire.
- **Animations** : passez par les préréglages (`Animation.islandOpen`…), qui respectent la vitesse choisie et « Réduire les animations ».
- **Style** : suivez le code environnant. Commentaires en anglais, interface en français.

## Proposer une modification

1. Créez une branche depuis `main`.
2. Vérifiez que `swift build -c release` compile **sans avertissement**.
3. Ouvrez une pull request en décrivant le changement, avec une capture si l'interface change.

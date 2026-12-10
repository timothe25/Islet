# Sécurité

Islet tourne en permanence sur des Mac personnels. Sa conception suit un principe simple : **ne demander que le strict nécessaire, et rien en silence.**

## Modèle de sécurité

| Mesure | Détail |
|---|---|
| **App Sandbox** | **Désactivée** depuis l'ajout des notifications : l'API d'Accessibilité, seule façon de lire les bannières de macOS, est bloquée dans le sandbox. Chaque capacité sensible reste soumise à une autorisation explicite de macOS (voir ci-dessous). |
| **Hardened Runtime** | Activé (pas d'injection de bibliothèques, pas de code non signé). Droits déclarés : calendriers et Apple Events uniquement (`Resources/Islet.entitlements`). |
| **Accessibilité** | Utilisée **uniquement** pour lire les bannières du Centre de notifications et déclencher leur bouton « Répondre ». Aucune autre app n'est inspectée, aucune frappe n'est enregistrée. Notifications gardées en mémoire (40 au plus), jamais écrites sur disque ni envoyées, effacées à la fermeture. Désactivable dans les Réglages. |
| **Apple Events** | **Musique** et **Spotify** pour la lecture, **Messages** uniquement pour envoyer une réponse que vous avez tapée. macOS demande l'autorisation « Automatisation » pour chaque app. |
| **Scripts** | Uniquement des scripts AppleScript constants écrits dans le code. Valeurs dynamiques : une position de lecture numérique (locale POSIX), et pour Messages le nom du destinataire et votre texte, **passés comme paramètres d'Apple Event** et jamais insérés dans le code du script (aucune injection possible). |
| **Pas de lancement d'apps** | Chaque script vérifie `is running` : Islet ne lance jamais un lecteur à votre place. |
| **Réseau** | Uniquement des requêtes HTTPS vers le CDN d'images Spotify (`*.scdn.co`, `*.spotifycdn.com`) pour les pochettes. Session éphémère, sans cookies ni cache disque, taille plafonnée. |
| **Images** | Décodées par ImageIO avec limite de taille et sous-échantillonnage (300 px). |
| **Calendrier** | L'accès n'est demandé que lorsque vous cliquez sur « Autoriser l'accès ». Lecture seule. |
| **Étagère** | Garde seulement des références en mémoire. Aucun fichier n'est copié, envoyé ou conservé après fermeture. |
| **Apps installées** | Pour savoir de quelle app vient une notification, Islet lit le nom et l'identifiant des apps des dossiers Applications standards (fichiers `Info.plist`). Rien d'autre n'est lu. |
| **Données** | Aucune télémétrie, aucun analytics, aucun compte. Les réglages sont dans `~/Library/Preferences/io.github.islet.Islet.plist`. |
| **Focus clavier** | La fenêtre de l'île ne prend le clavier que pendant que vous tapez une réponse, et le rend aussitôt à votre app. |
| **Permissions non demandées** | Ni Enregistrement de l'écran, ni Surveillance des entrées, ni micro/caméra, ni Accès complet au disque. |

## API privée utilisée

**Affichage sur l'écran verrouillé** : macOS n'offre pas d'API publique. Islet utilise `SkyLight` (via `dlsym`, comme yabai, Alcove ou boring.notch) pour placer sa fenêtre dans un espace de haut niveau. Cela ne donne aucun privilège supplémentaire et ne lit rien de l'écran. Si les symboles disparaissent, la fonction se désactive simplement. Option désactivable dans les Réglages.

## Signature des releases

Les releases sont signées avec le Hardened Runtime mais **pas notarisées** (la notarisation demande un compte Apple Developer payant). macOS demande donc une confirmation au premier lancement : voir la section Installation du README. Le script `scripts/package.sh` sait notariser si un Developer ID est disponible.

## Vérifier un téléchargement

Chaque release fournit un fichier `.sha256` :

```bash
shasum -a 256 -c Islet-1.0.0.dmg.sha256   # ou Islet-1.0.0.zip.sha256
codesign -dv --entitlements - /Applications/Islet.app   # liste exacte des droits
```

## Signaler une faille

Merci de **ne pas** ouvrir d'issue publique. Utilisez l'onglet *Security → Report a vulnerability* du dépôt GitHub (signalement privé). Réponse visée sous 7 jours.

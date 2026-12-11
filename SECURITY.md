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
| **Réseau** | Uniquement en HTTPS, sessions éphémères sans cookies ni cache disque : le CDN d'images Spotify (`*.scdn.co`, `*.spotifycdn.com`) pour les pochettes, et GitHub (`api.github.com`, téléchargements des releases) pour les mises à jour. Rien sur votre Mac n'est envoyé. |
| **Mises à jour** | Vérification de la dernière release publique au lancement puis toutes les 6 h (désactivable). Avant installation : l'image doit correspondre à l'empreinte SHA-256 publiée, et la nouvelle app doit être **signée par le même certificat** que celle installée (exigence désignée vérifiée par le framework Security). Sinon, l'installation est refusée. |
| **Images** | Décodées par ImageIO avec limite de taille et sous-échantillonnage (300 px). |
| **Calendrier** | L'accès n'est demandé que lorsque vous cliquez sur « Autoriser l'accès ». Lecture seule. |
| **Étagère** | Garde seulement des références en mémoire. Aucun fichier n'est copié, envoyé ou conservé après fermeture. |
| **Apps installées** | Pour savoir de quelle app vient une notification, Islet lit le nom et l'identifiant des apps des dossiers Applications standards (fichiers `Info.plist`). Rien d'autre n'est lu. |
| **Données** | Aucune télémétrie, aucun analytics, aucun compte. Les réglages sont dans `~/Library/Preferences/io.github.islet.Islet.plist`. |
| **Notes** | Enregistrées uniquement sur ce Mac, dans `~/Library/Application Support/Islet/Notes.json` (dossier en `700`, fichier en `600` : lisibles par vous seul). Jamais envoyées. Un fichier illisible n'est jamais écrasé : il est mis de côté (`Notes-<date>.bak.json`). Les croquis glissés vers une autre app passent par un PNG temporaire dans le dossier temporaire de votre session. |
| **Raccourci global** | La note rapide (⌃⌥N par défaut) utilise l'API « hot key » de Carbon : macOS ne transmet à Islet que cette combinaison. Aucune autorisation Accessibilité ou Surveillance des entrées n'est nécessaire, aucune autre frappe n'est vue. |
| **Focus clavier** | La fenêtre de l'île ne prend le clavier que pendant que vous tapez une réponse ou une note (ou dessinez, pour ⌘Z), et le rend à votre app dès que l'île se ferme. |
| **Permissions non demandées** | Ni Enregistrement de l'écran, ni Surveillance des entrées, ni micro/caméra, ni Accès complet au disque. |

## API privée utilisée

**Affichage sur l'écran verrouillé** : macOS n'offre pas d'API publique. Islet utilise `SkyLight` (via `dlsym`, comme yabai, Alcove ou boring.notch) pour placer sa fenêtre dans un espace de haut niveau. Cela ne donne aucun privilège supplémentaire et ne lit rien de l'écran. Si les symboles disparaissent, la fonction se désactive simplement. Option désactivable dans les Réglages.

## Signature des releases

Depuis la 1.1.0, les releases sont signées avec le **certificat du projet** (« Islet Local Signing ») et le Hardened Runtime. Ce certificat stable permet aux mises à jour de prouver leur origine, et à macOS de conserver vos autorisations d'une version à l'autre.

Elles ne sont **pas notarisées** (la notarisation demande un compte Apple Developer payant) : macOS demande donc une confirmation au premier lancement, voir la section Installation du README. Le script `scripts/package.sh` sait notariser si un Developer ID est disponible.

Vérifier le certificat d'une copie installée :

```bash
codesign -dr - /Applications/Islet.app
# designated => identifier "io.github.islet.Islet" and certificate leaf = H"478ce4c60bbc5a76fb98762e8c495d28dcc06e65"
```

## Vérifier un téléchargement

Chaque release fournit un fichier `.sha256` :

```bash
shasum -a 256 -c Islet-1.0.0.dmg.sha256   # ou Islet-1.0.0.zip.sha256
codesign -dv --entitlements - /Applications/Islet.app   # liste exacte des droits
```

## Signaler une faille

Merci de **ne pas** ouvrir d'issue publique. Utilisez l'onglet *Security → Report a vulnerability* du dépôt GitHub (signalement privé). Réponse visée sous 7 jours.

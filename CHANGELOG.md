# Historique des versions

## 1.5.1

- **Claude agit** : en plus de répondre, Claude lit vos fichiers, cherche et lit des pages web (ses sources s'affichent en liens), et, quand vous le lui demandez, modifie ou crée des fichiers et exécute des commandes. Toute action qui change quelque chose est d'abord présentée dans l'île : commande ou fichier concerné, aperçu de la modification, puis « Refuser », « Toujours » (pour la conversation) ou « Autoriser ». Claude travaille dans un dossier choisi en haut de l'onglet (dossier personnel par défaut). Réglage « Actions » dans Réglages › Apparence pour laisser Claude modifier les fichiers sans demander. La conversation garde une seule session Claude Code, arrêtée après 15 minutes d'inactivité, à l'effacement ou à la fermeture d'Islet.
- **Onglet Claude repensé** : les étapes (lecture, recherche web, commande, modification) apparaissent une à une avec leur état, puis se replient en un résumé dépliable ; la sortie d'une commande se déplie d'un clic. La réponse s'écrit à rythme régulier avec un fondu sur ses derniers caractères. La conversation ne saute plus à l'envoi ni à la réponse : elle glisse vers le bas sur le ressort de l'île et suit le texte tant que vous êtes en bas ; si vous remontez pour relire, rien ne bouge jusqu'à votre prochaine demande. L'en-tête dit ce que fait Claude (« Lit main.swift… », « Cherche sur le web… »), l'étoile tourne pendant le travail et se pose sans à-coup. Blocs de code avec bouton Copier. Point animé sur l'onglet quand Claude travaille ou attend.
- **Île fermée** : pendant que Claude travaille, l'encoche le montre ; une demande d'accord y reste affichée jusqu'à votre réponse, et la réponse terminée s'y annonce. Un clic ouvre l'onglet Claude.
- **Claude Desktop** : quand une tâche se termine ou que Claude attend votre réponse, l'île l'annonce avec la fin de sa réponse et le projet, et la bannière de Claude n'apparaît plus du tout : elle est escamotée dès sa création (avant même d'être visible), puis fermée ; les bannières des autres apps s'affichent normalement. Un clic ouvre la bonne conversation. L'arrivée est fluide dès la première image : la fenêtre est préparée avant que l'île ne s'ouvre, les fichiers de Claude sont lus en arrière-plan, et la carte est préchauffée au lancement. Les annonces successives s'enchaînent sans que l'île se replie (« +2 »), et restent affichées tant que le pointeur est dessus. Les fins de tâche répétées (même session, même texte) sont bien interceptées à chaque fois. Les tâches Claude Code sont repérées même sans bannière, via les sessions de Claude Desktop sur ce Mac. Réglages › Notifications › Claude Desktop.

## 1.5.0

- **Claude** (nouvel onglet) : posez une question rapide à Claude sans quitter ce que vous faites. La réponse s'affiche en direct dans l'île, avec suite de conversation, copie, reformulation et arrêt. Raccourcis « Résumer / Expliquer / Corriger / Traduire » appliqués au texte copié (le presse-papiers n'est lu qu'au clic). Passe par Claude Code et le compte Claude de ce Mac, sans clé API ; connexion possible depuis l'île si besoin. Modèle et profondeur des réponses dans Réglages › Apparence. Aucun processus en arrière-plan : l'outil ne tourne que le temps d'une réponse, et rien n'est conservé.
- **Étagère** : déposer des fichiers ou des dossiers sur l'encoche fonctionne vraiment. Le serveur de fenêtres ne livrait jamais le glisser-déposer à l'île, placée dans l'espace de l'écran verrouillé : une fenêtre de dépôt invisible prend le relais pendant un glisser de fichiers, avec un filet de secours au relâchement. Dès qu'un glisser de fichiers commence, l'encoche affiche « Déposer » ; la zone de dépôt déborde largement autour de l'encoche.
- **Onglets** : ordre libre dans Réglages › Apparence (glisser-déposer ou flèches), avec l'interrupteur de chaque onglet sur la même ligne.
- **Centre audio** : fermeture soignée, identique quelle que soit la façon de fermer (icône, clic ailleurs, Échap) : la bulle se replie vers sa flèche puis s'efface, et repart d'où elle en était si on la rouvre pendant l'animation. L'ombre ne saute plus au clic à l'extérieur (elle est désormais dessinée par Islet, et non plus par macOS qui la change dès que la fenêtre perd le focus).
- **Île en Liquid Glass** : elle ne vire plus au presque noir quand elle prend le clavier (saisie d'une note, d'une question à Claude) ou après un clic alors qu'Islet était l'app active ; le verre garde le même aspect en toutes circonstances.

## 1.4.0

- **Notes** (nouvel onglet) : notes et croquis rapides, enregistrés sur ce Mac uniquement. L'île s'étire en hauteur sur cet onglet pour laisser de la place.
  - **Note rapide depuis n'importe quelle app** : ⌃⌥N ouvre l'île sur une note vierge, prête à écrire ; Échap (ou ⌃⌥N) la referme. Raccourci au choix dans Réglages › Général, sans aucune autorisation.
  - **Texte** : la première ligne devient le titre, `- ` lance une liste à puces, `[] ` une liste de cases à cocher (clic sur le cercle pour cocher). Les listes continuent au Retour.
  - **Croquis** : stylo dont l'épaisseur suit la vitesse du geste, surligneur, ligne, flèche, rectangle, ellipse (⇧ pour contraindre), gomme, 7 couleurs, 3 épaisseurs, annuler / rétablir. **Maintenez à la fin d'un trait** pour le redresser en ligne, rectangle ou ellipse.
  - Copier ou glisser une note vers une autre app (le croquis devient une image PNG sur fond blanc). Une note supprimée se récupère quelques secondes avec « Annuler ».
  - Rendu en Core Animation : rien n'est redessiné pendant un tracé à part le trait en cours ; enregistrement différé, hors du fil principal.
- Menu de l'icône d'Islet : « Nouvelle note ».
- **Étagère** : glisser des fichiers sur l'île fonctionne de nouveau (ouverture sur l'Étagère et dépôt), y compris depuis le Finder.
- **Changement d'onglet** plus fluide : la page précédente s'efface aussitôt et la suivante glisse juste derrière, sans superposition ; la fenêtre ne se redimensionne plus pendant l'animation.
- **Île ouverte** : un clic sur une zone vide de l'île (notamment en Liquid Glass) ne la referme plus et n'atteint plus l'app en dessous ; seul un clic à l'extérieur la ferme.

## 1.3.1

- **Centre audio** : le pourcentage défile avec la même animation sur tous les curseurs (sortie, micro, sons système), plus seulement sur les applications.
- **README** : captures de l'onglet Capture, de l'enregistrement et de la capture enregistrée.

## 1.3.0

- **Capture d'écran** depuis l'île (nouvel onglet « Capture ») : écran, fenêtre ou zone en photo, écran ou zone en vidéo. Sélecteur de zone maison pour les vidéos et les captures retardées (dimensions en direct, zone déplaçable et mémorisée). Délai avec compte à rebours dans l'encoche, presse-papiers, curseur, micro, clics. Enregistrement visible dans l'encoche (point rouge et durée, clic pour arrêter) et dans la barre des menus. La capture terminée apparaît dans l'encoche, prête à être glissée vers une app, copiée, ouverte, mise sur l'étagère ou jetée.
- **Déverrouillage** : le cadenas ouvert est aspiré vers la caméra pendant que l'île se replie en douceur, au lieu de disparaître d'un coup.
- **Au repos**, l'île se cache entièrement derrière l'encoche : plus de fine bande noire visible en dessous.
- **Centre audio** : la bulle s'ouvre en jaillissant de sa flèche (ressort doux), ne change plus d'apparence au premier clic et reste lisible sur tous les fonds d'écran.

## 1.2.0

- **Centre audio** dans la barre des menus (clic sur l'icône d'Islet) : lecture en cours, volume et appareil de sortie, micro (gain, mute, choix du micro), volume propre à Musique et Spotify avec mute, volume des alertes. Clic droit : menu classique.
- L'île est parfaitement centrée sur la caméra (macOS déclare des zones de menu asymétriques d'un point).

## 1.1.0

- **Mises à jour automatiques** : Islet annonce les nouvelles versions dans l'encoche et s'installe en un clic (empreinte et signature vérifiées), puis se relance.
- **Étagère** : glisser un fichier depuis le Finder ne ferme plus l'île. Elle se ferme désormais au relâchement d'un clic à l'extérieur, pas au début d'un glisser.
- Releases signées avec le certificat du projet : les autorisations macOS sont conservées d'une version à l'autre.
- Installation par image disque (`.dmg`) avec fenêtre d'installation.

## 1.0.0

Première version publique.

- **Île** : se fond dans l'encoche, s'ouvre au clic ou d'un balayage, se ferme d'un clic à l'extérieur. Ouverture qui épouse la forme de l'encoche, préchauffée pour rester fluide dès la première fois.
- **Musique** : Musique et Spotify, pochette au format réel (bandes noires retirées), égaliseur, aperçu du titre au changement de morceau, commandes et volume.
- **Notifications** : affichage à l'arrivée, liste en cartes Liquid Glass, réponse directe (bouton « Répondre » natif, et AppleScript pour Messages), ouverture au clic.
- **Minuteur** : préréglages, +1 min, pause, anneau dans l'encoche, alerte à la fin.
- **Calendrier** : semaine en cours, événements du jour, rappel 5 min avant.
- **Activités système** : volume, recharge et batterie faible, écran verrouillé, connexion d'appareils audio avec modèles 3D animés.
- **Étagère** de fichiers avec AirDrop.
- **Personnalisation** : thème sombre / clair / auto, Liquid Glass, couleur d'accent, taille, vitesse des animations, ombre, liseré, onglets visibles.
- **Confidentialité** : aucune télémétrie, notifications en mémoire uniquement, Hardened Runtime.

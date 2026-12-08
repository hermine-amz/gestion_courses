# ShopTrack — Gestion Courses

Application Flutter de **gestion des courses et du budget**, reliée à des **boutiques de proximité**.
L'utilisateur prépare sa liste de courses, suit son portefeuille et son budget mensuel, trouve les boutiques autour de lui sur une carte et passe commande. Les commerçants gèrent leurs produits et leurs commandes depuis un tableau de bord dédié.

Projet réalisé en équipe de 5, sur Android, iOS, Web et desktop, avec Firebase comme backend.

## Fonctionnalités

**Compte utilisateur**
- Inscription, connexion et déconnexion (Firebase Auth)
- Mot de passe oublié : envoi d'un lien de réinitialisation par e-mail
- Profil : nom, e-mail, solde du portefeuille

**Courses**
- Créer, modifier et supprimer des courses : titre, description, montant estimé, priorité (haute, moyenne, basse), date limite, article essentiel ou non
- Liste par mois, tri par priorité, date limite, date de création ou montant
- Filtre « Seulement les essentiels »
- Sélection multiple avec total en FCFA, courses marquées comme faites
- Synchronisation en temps réel avec Firestore

**Portefeuille et budget**
- Solde, dépenses et budget restant calculés automatiquement
- Recharge du portefeuille, historique des transactions
- Budget mensuel avec alertes en cas de dépassement
- Statistiques des dépenses du mois

**Boutiques et commandes**
- Liste et fiche détaillée des boutiques (adresse, contact, produits)
- Commande à partir des courses : choix de la boutique, calcul du total, débit du portefeuille et crédit de la boutique
- Suivi des commandes (en cours, livrée) et historique
- Inscription d'une boutique et tableau de bord commerçant : produits avec photos, commandes, statistiques

**Carte et itinéraires**
- Position de l'utilisateur (geolocator) et boutiques sur une carte OpenStreetMap (flutter_map)
- Distance de chaque boutique, liste triée de la plus proche à la plus loin
- Itinéraire routier tracé dans l'application avec distance et durée (service OSRM), ou trajet à vol d'oiseau si le service ne répond pas
- Ouverture dans Google Maps pour la navigation guidée

## Technologies

| Domaine | Outils |
|---|---|
| Interface | Flutter, Material 3, Google Fonts |
| État | Provider |
| Backend | Firebase Auth, Cloud Firestore, Firebase Storage |
| Carte | flutter_map + OpenStreetMap, geolocator, OSRM (itinéraires), url_launcher |

## Lancer le projet

Prérequis : Flutter 3.x et un projet Firebase configuré (`lib/firebase_options.dart`, `android/app/google-services.json`).

```bash
flutter pub get
flutter run            # appareil ou émulateur connecté
flutter run -d chrome  # version web
```

## Structure

```
lib/
├── main.dart                 # point d'entrée, Firebase et Provider
├── screens/                  # accueil, connexion, inscription, profil, carte
├── pages/                    # liste et formulaire des courses
├── models/ · services/       # utilisateur, courses, commandes, authentification
├── gestion_portefeuille/     # portefeuille, transactions, budget, statistiques
├── gestion_boutiques/        # boutiques, produits, commandes, tableau de bord commerçant
├── widgets/ · constants/     # composants réutilisables, couleurs, thème
```

## Équipe

| Membre | Partie |
|---|---|
| Mary-Shanna | Page d'accueil, navigation, profil utilisateur |
| Albine | Courses : création, modification, suppression, priorités |
| Evodie | Portefeuille et gestion du budget |
| Jenny | Boutiques, détails et commandes |
| Hermine | Géolocalisation, carte et itinéraires ; tableau de bord des commandes |

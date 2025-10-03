# Project Blueprint

## Overview

This document outlines the structure and functionality of the Flutter Marketplace App. The application allows users to create an account, log in, browse posts from other users, and create their own posts. It utilizes Firebase for authentication, data storage (Firestore), and file storage (Firebase Storage).

## Project Structure

The project is organized into the following main directories:

-   `lib/`: Contains the main application code.
    -   `main.dart`: The entry point of the application.
    -   `pages/`: Contains the different screens of the application.
    -   `widgets/`: Contains reusable UI components.
-   `firebase/`: Contains Firebase configuration files.
-   `test/`: Contains application tests.

## Dependencies

The application relies on the following key dependencies:

-   `flutter`: The core Flutter framework.
-   `firebase_core`: For initializing Firebase services.
-   `firebase_auth`: For user authentication.
-   `cloud_firestore`: For a cloud-based NoSQL database.
-   `firebase_storage`: For storing user-generated content like images.
-   `image_picker`: For selecting images from the device's gallery or camera.
-   `google_sign_in`: For Google authentication.
-   `flutter_animate`: For animations.
-   `uuid`: For generating unique IDs.
-   `file_picker`: For picking files.
-   `firebase_app_check`: For protecting backend resources.

## Pages and Functionality

### 1. `lib/main.dart`

**Purpose:** The entry point of the application.

**Functionality:**

-   Initializes Firebase and Firebase App Check.
-   Sets up the main theme of the application.
-   Uses a `StreamBuilder` to listen for authentication state changes and directs the user to the appropriate screen:
    -   If the user is logged in, it shows the `HomePage`.
    -   If the user is not logged in, it shows the `LoginPage`.

### 2. `lib/pages/login_page.dart`

**Purpose:** Handles user authentication, including sign-in and sign-up.

**Functionality:**

-   **Tabbed Interface:** Provides a tabbed view for "Sign In" and "Sign Up".
-   **Sign In:**
    -   Allows users to sign in with their email and password.
    -   Provides a "Sign in with Google" option.
    -   Includes a "Continue as Guest" option.
    -   Handles authentication errors and displays appropriate messages.
-   **Sign Up:**
    -   Allows new users to create an account with their name, username, age, email, and password.
    -   Validates the username for length and allowed characters.
    -   Checks for username uniqueness in Firestore.
    -   Creates a user document in the `users` collection in Firestore with the user's information.

### 3. `lib/pages/create_account_page.dart`

**Purpose:** A dedicated page for creating a new user account.

**Functionality:**

-   Provides text fields for username, email, and password.
-   Handles account creation using `FirebaseAuth`.
-   Updates the user's display name.
-   Redirects the user to the home page upon successful account creation.

### 4. `lib/pages/home_page.dart`

**Purpose:** The main screen of the application, displaying a feed of posts.

**Functionality:**

-   **App Bar:** Displays the app title ("mPlace") and icons for notifications and messages.
-   **Story Feed:**
    -   Displays a horizontal list of stories at the top of the feed.
    -   Includes a "Your Story" button to add a new story.
-   **Post Feed:**
    -   Displays a vertical list of posts from all users, ordered by timestamp.
    -   Each post is displayed using the `PostWidget`.
-   **Bottom Navigation Bar:** Provides navigation to different sections of the app:
    -   **Home:** The current screen.
    -   **Search:** Navigates to the `SearchPage`.
    -   **Post:** Navigates to the `PostPage` to create a new post.
    -   **Car:** Navigates to a ride share page(Not yet implemented)
    -   **Profile:** Navigates to the `ProfilePage` of the current user.

### 5. `lib/pages/post_page.dart`

**Purpose:** Allows users to create a new post.

**Functionality:**

-   **Image/Video Selection:** Allows users to select an image or video from their device.
-   **Post Content:** Provides a text field for the post description and price.
-   **Post Creation:**
    -   Uploads the selected media to Firebase Storage.
    -   Creates a new post document in the `posts` collection in Firestore with the post details, including the media URL, description, price, author, and timestamp.
-   **Post Type:** Allows the user to select the post type (e.g., "Regular Post", "Story").

### 6. `lib/pages/post_detail_page.dart`

**Purpose:** Displays the details of a single post and shows more posts by the same user.

**Functionality:**

-   Displays the selected post using the `PostCard` widget.
-   Fetches and displays a list of other posts by the same author.

### 7. `lib/pages/profile_page.dart`

**Purpose:** Displays the profile of the current user.

**Functionality:**

-   **User Information:** Displays the user's profile picture, username, and bio.
-   **User Posts:** Displays a grid of the user's posts.
-   **Follow/Unfollow:** (Functionality to be added)
-   **Edit Profile:** (Functionality to be added)
-   **Sign Out:** Allows the user to sign out of the application.

### 8. `lib/pages/search_page.dart`

**Purpose:** Allows users to search for other users.

**Functionality:**

-   **Search Bar:** Provides a search bar to enter a username.
-   **User List:** Displays a list of users that match the search query.
-   **Navigation:** Allows the user to navigate to the profile of a selected user.

### 9. `lib/pages/ride_page.dart`

**Purpose:** Allows users to ride share or request delivery services.

**Functionality:**

-   **Map Integration:** Provides a map for users to see the current location.
-   **Ride Request:** Request a drop off car (x, xl, xxl), Request a delivery driver    
-   **Ride Share:** Share a ride 
-   **Ride History** show history of rides
-   **Driver List:** Displays closest driver to you.
-   **Navigation:** Allows the user to navigate to the other pages.
## Widgets

### 1. `lib/widgets/post_widget.dart`

**Purpose:** A reusable widget to display a single post in the feed.

**Functionality:**

-   Displays the post author's username and profile picture.
-   Displays the post's image or video.
-   Displays the post's description and price.
-   Includes buttons for liking, commenting, and sharing the post.
-   Shows the number of likes and comments.
-   Navigates to the `PostDetailPage` when the post is tapped.

### 2. `lib/widgets/post_card.dart`

**Purpose:** A card-style widget for displaying a post, used in the `PostDetailPage`.

**Functionality:**

-   Similar to `PostWidget`, but with a slightly different layout for the detail page.
-   Displays post details and provides interaction options.

### 3. `lib/widgets/main_logo_widget.dart`

**Purpose:** A simple widget to display the main application logo.

**Functionality:**

-   Displays the "mPlace" logo with styling.

### 4. `lib/widgets/comment_section.dart`

**Purpose:** A widget for displaying and adding comments to a post.

**Functionality:**

-   Displays a list of comments for a given post.
-   Provides a text field to add a new comment.
-   Handles the submission of new comments to Firestore.

### 5. `lib/widgets/post_grid.dart`

**Purpose:** A widget to display a grid of posts, used on the profile page.

**Functionality:**

-   Displays a grid of post thumbnails.
-   Navigates to the `PostDetailPage` when a post is tapped.

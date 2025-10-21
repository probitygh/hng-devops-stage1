# Automated Docker Deployment Script

This project provides a **fully automated Bash script** (`deploy.sh`) to deploy any **Dockerized application** to a **remote Ubuntu server**  AWS EC2.  
It handles everything from preparing the server environment, cloning your repository, building Docker containers, configuring Nginx as a reverse proxy, and validating the deployment.

## Features.

-  Fully automated — from code clone to live app  
-  Works with both **Dockerfile** and **docker-compose.yml** setups  
-  Auto-installs Docker, Docker Compose, and Nginx on your remote server  
-  Configures **Nginx reverse proxy** to expose your app via port 80  
-  Supports GitHub repositories (via Personal Access Token authentication)  
-  Detailed logs with timestamps saved automatically  
-  Includes a **cleanup** function to remove all deployed resources safely  



## Prerequisites

Before running the script, ensure you have the following:

1. **SSH Key File**
   - You must have your private key file `.pem` in your **Local machine** folder.
   - If stored elsewhere, edit the variable `DEFAULT_SSH_KEY` inside the script.

2. **Remote Server (Ubuntu)**
   - A running Ubuntu instance AWS EC2
   - Ensure port **22 (SSH)** , **(5000 App port)** and **80 (HTTP)** are open in your firewall/security group.

3. **Local Machine**
   - Bash shell (Linux, macOS, or Git Bash on Windows)
   - Git installed

4. **GitHub Access**
   - Your application must be hosted in a GitHub repository.
   - You need a **Personal Access Token (PAT)** with repo read access.

---

## 📦 Installation & Setup

Clone this repository or download the `deploy.sh` file:

```bash
git clone https://github.com/<your-username>/<your-repo>.git

cd <your-repo>
chmod +x deploy.sh

To start deployment:

./deploy.sh
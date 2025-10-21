#!/bin/bash

set -e  # Exit on any error

# Configuration - EDIT THESE PATHS IF NEEDED
DEFAULT_SSH_KEY="$HOME/Downloads/HNG13.pem"
LOG_FILE="deploy_$(date +%Y%m%d).log"

# Logging setup
exec > >(tee -a "$LOG_FILE") 2>&1

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $1"
}

# Error handling
trap 'log "ERROR: Script failed at line $LINENO. Check $LOG_FILE for details."; exit 1' ERR

check_ssh_key() {
    log "Checking for SSH key at: $DEFAULT_SSH_KEY"
    
    if [[ ! -f "$DEFAULT_SSH_KEY" ]]; then
        log "ERROR: SSH key not found at: $DEFAULT_SSH_KEY"
        log "Please make sure HNG13.pem is in your Downloads folder"
        exit 1
    fi
    
    # Set secure permissions
    chmod 400 "$DEFAULT_SSH_KEY" 2>/dev/null || log "Warning: Could not change key permissions"
    
    SSH_KEY_PATH="$DEFAULT_SSH_KEY"
    log "SSH key found and configured: $SSH_KEY_PATH"
}

test_ssh_connection() {
    log "Testing SSH connection to $USERNAME@$SERVER_IP"
    
    if ! ssh -i "$SSH_KEY_PATH" -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no "$USERNAME@$SERVER_IP" "echo 'SSH connection successful'"; then
        log "ERROR: Cannot connect to server. Please check:"
        log "  - Username: $USERNAME"
        log "  - Server IP: $SERVER_IP" 
        log "  - SSH key permissions"
        exit 1
    fi
    log "SSH connection test passed"
}

# Task 1: Collect Parameters
collect_parameters() {
    log "=== COLLECTING DEPLOYMENT PARAMETERS ==="
    
    read -p "Enter Git Repository URL: " GIT_URL
    if [[ ! "$GIT_URL" =~ ^https://.* ]]; then
        log "ERROR: Invalid Git URL format. Must start with https://"
        exit 1
    fi
    
    read -s -p "Enter Personal Access Token: " PAT
    echo
    if [[ -z "$PAT" ]]; then
        log "ERROR: Personal Access Token cannot be empty"
        exit 1
    fi
    
    read -p "Enter branch name [main]: " BRANCH
    BRANCH=${BRANCH:-main}
    
    read -p "Enter server username [ubuntu]: " USERNAME
    USERNAME=${USERNAME:-ubuntu}
    
    read -p "Enter server IP address: " SERVER_IP
    if [[ -z "$SERVER_IP" ]]; then
        log "ERROR: Server IP cannot be empty"
        exit 1
    fi
    
    read -p "Enter application port [8080]: " APP_PORT
    APP_PORT=${APP_PORT:-8080}
    
    log "Parameters collected successfully"
}

# Task 2: Clone Repository
clone_repository() {
    log "=== CLONING REPOSITORY ==="
    
    # Extract repo name from URL
    REPO_NAME=$(basename "$GIT_URL" .git)
    log "Repository name: $REPO_NAME"
    
    # Insert PAT into URL for authentication
    AUTH_URL=$(echo "$GIT_URL" | sed "s|https://|https://$PAT@|")
    
    if [ -d "$REPO_NAME" ]; then
        log "Repository exists, pulling latest changes"
        cd "$REPO_NAME"
        git checkout "$BRANCH" 2>/dev/null || git checkout -b "$BRANCH"
        git pull origin "$BRANCH"
    else
        log "Cloning new repository from: $GIT_URL"
        git clone -b "$BRANCH" "$AUTH_URL" || {
            log "ERROR: Failed to clone repository. Check URL, PAT, and branch name"
            exit 1
        }
        cd "$REPO_NAME"
    fi
    
    log "Repository ready: $(pwd)"
}

# Task 3: Verify Docker Files
verify_docker_files() {
    log "=== VERIFYING DOCKER CONFIGURATION ==="
    
    if [[ -f "Dockerfile" ]]; then
        log "Dockerfile found - will use docker build"
        DEPLOY_METHOD="docker"
    elif [[ -f "docker-compose.yml" ]]; then
        log "docker-compose.yml found - will use docker-compose"
        DEPLOY_METHOD="compose"
    else
        log "ERROR: No Dockerfile or docker-compose.yml found in the repository"
        exit 1
    fi
    
    log "Docker configuration verified"
}

# Task 4 & 5: Prepare Remote Server
prepare_remote_server() {
    log "=== PREPARING REMOTE SERVER ==="
    
    test_ssh_connection
    
    log "Installing and configuring dependencies on remote server..."
    
    ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no "$USERNAME@$SERVER_IP" << 'EOF'
set -e

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $1"
}

log "Starting server preparation..."

# Update system
sudo apt-get update -y

# Install Docker
if ! command -v docker &> /dev/null; then
    log "Installing Docker..."
    sudo apt-get install -y docker.io
else
    log "Docker already installed"
fi

# Install Docker Compose
if ! command -v docker-compose &> /dev/null; then
    log "Installing Docker Compose..."
    sudo apt-get install -y docker-compose
else
    log "Docker Compose already installed"
fi

# Install Nginx
if ! command -v nginx &> /dev/null; then
    log "Installing Nginx..."
    sudo apt-get install -y nginx
else
    log "Nginx already installed"
fi

# Add user to docker group if not already
if ! groups $USER | grep -q docker; then
    log "Adding user to docker group..."
    sudo usermod -aG docker $USER
fi

# Start and enable services
sudo systemctl enable docker
sudo systemctl start docker
sudo systemctl enable nginx
sudo systemctl start nginx

log "Server preparation completed successfully"

# Verify installations
echo "=== VERSIONS ==="
docker --version
docker-compose --version
nginx -v
EOF

    log "Remote server preparation completed"
}

# Task 6: Deploy Application
deploy_application() {
    log "=== DEPLOYING APPLICATION ==="
    
    # Get repository name again since we're in a subdirectory
    REPO_NAME=$(basename "$(git rev-parse --show-toplevel)")
    
    log "Transferring files to remote server..."
    
    # Transfer files to server
    if ! scp -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -r . "$USERNAME@$SERVER_IP:~/$REPO_NAME"; then
        log "ERROR: Failed to transfer files to server"
        exit 1
    fi
    
    log "Building and starting application on remote server..."
    
    # Deploy on remote server
    ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no "$USERNAME@$SERVER_IP" << EOF
set -e

cd ~/$REPO_NAME

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - \$1"
}

# Stop existing containers if any
log "Stopping any existing containers..."
sudo docker stop ${REPO_NAME}-container 2>/dev/null || true
sudo docker rm ${REPO_NAME}-container 2>/dev/null || true

if [[ "$DEPLOY_METHOD" == "docker" && -f "Dockerfile" ]]; then
    log "Building Docker image..."
    sudo docker build -t $REPO_NAME-image .
    
    log "Starting Docker container..."
    sudo docker run -d -p $APP_PORT:$APP_PORT --name ${REPO_NAME}-container $REPO_NAME-image
    
elif [[ "$DEPLOY_METHOD" == "compose" && -f "docker-compose.yml" ]]; then
    log "Starting with Docker Compose..."
    sudo docker-compose down 2>/dev/null || true
    sudo docker-compose up -d
fi

log "Waiting for application to start..."
sleep 10

# Check if container is running
if sudo docker ps | grep -q "${REPO_NAME}-container\\|$REPO_NAME"; then
    log "Container is running successfully"
else
    log "WARNING: Container may not be running. Checking all containers:"
    sudo docker ps -a
fi

# Check application logs
log "Application logs:"
sudo docker logs ${REPO_NAME}-container 2>/dev/null || sudo docker-compose logs 2>/dev/null || echo "No logs available"

EOF

    log "Application deployment completed"
}

# Task 7: Configure Nginx
configure_nginx() {
    log "=== CONFIGURING NGINX REVERSE PROXY ==="
    
    ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no "$USERNAME@$SERVER_IP" << EOF
set -e

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - \$1"
}

# Create nginx configuration
log "Creating Nginx configuration..."
sudo bash -c "cat > /etc/nginx/sites-available/$REPO_NAME << 'NGINXCFG'
server {
    listen 80;
    server_name _;

    location / {
        proxy_pass http://localhost:$APP_PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINXCFG"


# Enable site
sudo ln -sf /etc/nginx/sites-available/$REPO_NAME /etc/nginx/sites-enabled/
sudo rm -f /etc/nginx/sites-enabled/default 2>/dev/null || true

# Test configuration
log "Testing Nginx configuration..."
sudo nginx -t

# Reload nginx
log "Reloading Nginx..."
sudo systemctl reload nginx

log "Nginx configuration completed"
EOF

    log "Nginx reverse proxy configured"
}

# Task 8: Validate Deployment
validate_deployment() {
    log "=== VALIDATING DEPLOYMENT ==="
    
    ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no "$USERNAME@$SERVER_IP" << EOF
set -e

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - \$1"
}

log "=== VALIDATION CHECKS ==="

# Check Docker containers
log "1. Checking Docker containers:"
sudo docker ps

# Check Nginx status
log "2. Checking Nginx status:"
sudo systemctl status nginx --no-pager | head -10

# Test application internally
log "3. Testing application on port $APP_PORT:"
if curl -f -s -o /dev/null -w "HTTP Status: %{http_code}\n" http://localhost:$APP_PORT; then
    log "✓ Application responding internally"
else
    log "✗ Application not responding internally"
    exit 1
fi

# Test through Nginx
log "4. Testing through Nginx (port 80):"
if curl -f -s -o /dev/null -w "HTTP Status: %{http_code}\n" http://localhost; then
    log "✓ Nginx proxy working"
else
    log "✗ Nginx proxy not working"
    exit 1
fi

log "✓ All validation checks passed!"
EOF

    log "Deployment validation completed"
}

# Cleanup function
cleanup() {
    log "=== CLEANUP ==="
    
    read -p "Do you want to cleanup (remove) the deployed application? (y/N): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        log "Starting cleanup..."
        
        ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no "$USERNAME@$SERVER_IP" << EOF
set -e

# Stop and remove containers
sudo docker stop ${REPO_NAME}-container 2>/dev/null || true
sudo docker rm ${REPO_NAME}-container 2>/dev/null || true
sudo docker-compose down 2>/dev/null || true

# Remove Docker images
sudo docker rmi ${REPO_NAME}-image 2>/dev/null || true

# Remove Nginx config
sudo rm -f /etc/nginx/sites-available/$REPO_NAME
sudo rm -f /etc/nginx/sites-enabled/$REPO_NAME
sudo systemctl reload nginx

# Remove application files
rm -rf ~/$REPO_NAME

echo "Cleanup completed"
EOF
        
        log "Cleanup finished"
    else
        log "Cleanup skipped"
    fi
}

# Main deployment function
main() {
    log "🚀 STARTING AUTOMATED DEPLOYMENT SCRIPT"
    
    # Check for SSH key first
    check_ssh_key
    
    # Collect user inputs
    collect_parameters
    
    # Clone and setup repository
    clone_repository
    
    # Verify Docker configuration
    verify_docker_files
    
    # Prepare remote server
    prepare_remote_server
    
    # Deploy application
    deploy_application
    
    # Configure Nginx
    configure_nginx
    
    # Validate deployment
    validate_deployment
    
    log "✅ DEPLOYMENT COMPLETED SUCCESSFULLY!"
    log "🌐 Your application should be available at: http://$SERVER_IP"
    log "📋 Detailed logs saved in: $LOG_FILE"
}

# Help function
show_help() {
    echo "Usage: $0 [OPTIONS]"
    echo "Deploy a Dockerized application to a remote server"
    echo ""
    echo "This script automatically uses HNG13.pem from your Downloads folder"
    echo ""
    echo "Options:"
    echo "  --cleanup    Remove deployed resources"
    echo "  --help       Show this help message"
    echo ""
    echo "Requirements:"
    echo "  - HNG13.pem file in Downloads folder"
    echo "  - Git repository with Dockerfile or docker-compose.yml"
    echo "  - Personal Access Token for GitHub"
    echo "  - Remote Ubuntu server credentials"
}

# Parse command line arguments
case "${1:-}" in
    --cleanup)
        # Get minimal info for cleanup
        read -p "Enter server username [ubuntu]: " USERNAME
        USERNAME=${USERNAME:-ubuntu}
        read -p "Enter server IP address: " SERVER_IP
        read -p "Enter repository name: " REPO_NAME
        check_ssh_key
        cleanup
        ;;
    --help)
        show_help
        ;;
    *)
        main
        ;;
esac
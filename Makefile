NAME		= inception
COMPOSE		= srcs/docker-compose.yml
ENV			= srcs/.env
LOGIN		= $(shell whoami)
DATA_DIR	= /home/$(LOGIN)/data

all: up

up: data_dirs
	@echo "Building and starting $(NAME)..."
	docker compose -f $(COMPOSE) --env-file $(ENV) up --build -d

down:
	@echo "Stopping $(NAME)..."
	docker compose -f $(COMPOSE) --env-file $(ENV) down

stop:
	@echo "Stopping containers without removing them..."
	docker compose -f $(COMPOSE) --env-file $(ENV) stop

start:
	@echo "Starting existing containers..."
	docker compose -f $(COMPOSE) --env-file $(ENV) start

restart: down up

clean: down
	@echo "Removing containers, networks and images for $(NAME)..."
	docker compose -f $(COMPOSE) --env-file $(ENV) down --rmi all

fclean: clean
	@echo "Removing volumes and data directories..."
	docker volume rm srcs_wordpress_data srcs_mariadb_data 2>/dev/null || true
	sudo rm -rf $(DATA_DIR)/wordpress $(DATA_DIR)/mariadb

prune: fclean
	@echo "Full system prune (all unused Docker resources)..."
	docker system prune -a -f --volumes

re: fclean all

data_dirs:
	@mkdir -p $(DATA_DIR)/wordpress
	@mkdir -p $(DATA_DIR)/mariadb

logs:
	docker compose -f $(COMPOSE) --env-file $(ENV) logs -f

ps:
	docker compose -f $(COMPOSE) --env-file $(ENV) ps

.PHONY: all up down stop start restart clean fclean prune re data_dirs logs ps

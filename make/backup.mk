.PHONY: backup restore gwc-export gwc-import

##@ Respaldos

backup: ## Respaldar geoserver_data en backups/ (sin gwc, heapdumps ni ortofotos)
	@$(LIB)
	banner 'BACKUP'
	umask 077
	mkdir -p $(BACKUP_DIR)
	chmod 700 $(BACKUP_DIR)
	file=$(BACKUP_DIR)/geoserver_data_$$(date +%Y%m%d_%H%M%S).tar.gz
	docker exec -u root sextante find /opt/geoserver/data_dir \( -name 'global.xml.*.tmp' -o -name 'wfs.xml.*.tmp' -o -name 'wms.xml.*.tmp' \) -delete 2>/dev/null || true
	run_step 'Respaldar' backup_data_dir "$$file"
	rule
	printf '  %sBackup%s  %s (%s)\n\n' "$$C_GREEN" "$$C_RESET" "$$file" "$$(du -h "$$file" | cut -f1)"

gwc-export: ## Empaquetar el cache de tiles para llevarlo a otro entorno (MAX_Z=13)
	@$(LIB)
	banner 'GWC' 'export'
	rule
	bash scripts/gwc-cache.sh export $(ARGS)

gwc-import: ## Restaurar un cache de tiles exportado (ARGS=<archivo>)
	@$(LIB)
	banner 'GWC' 'import'
	rule
	bash scripts/gwc-cache.sh import $(ARGS)

restore: ## Restaurar un respaldo, con selector
	@$(LIB)
	banner 'RESTORE'
	file=$$(pick_backup)
	row 'Archivo' "$$(du -h "$$file" | cut -f1)" "$$C_GREEN" "$$file"
	confirm 'Esto reemplaza geoserver_data/ (conserva gwc/, heapdumps/ y ortofotos).' 'restaurar'
	rule
	run_step 'Down' dc prod down
	ensure_network
	ensure_data_dirs
	run_step 'Restaurar' restore_data_dir "$$file"
	run_step 'Up' dc prod up -d
	run_step 'Esperar' wait_geoserver
	run_step 'Admin' bash scripts/reset-admin.sh
	export GEOSERVER_AUTH_FORZAR=basic
	init_all
	rule
	printf '\n'

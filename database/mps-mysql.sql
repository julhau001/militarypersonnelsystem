-- Military Personnel System | Helix | Этап 6 | Миграции 001–004
-- MySQL 8.4 / InnoDB / utf8mb4
-- Для новой установки выберите базу данных вашей Helix Schema.
-- Таблицы Helix и данные игроков в этот файл не входят.
-- Для обновления уже установленной MPS используйте штатные миграции плагина.
-- При первом запуске плагин загрузит справочники для настроенных фракций.

SET NAMES utf8mb4;

-- Служебные записи версий добавляются только при первой установке.
SET @mps_new_install = (
    SELECT COUNT(*) = 0 FROM information_schema.tables
    WHERE table_schema = DATABASE() AND LEFT(table_name, 7) = 'ix_mps_'
);

-- 01. Версии миграций и контрольные суммы
CREATE TABLE IF NOT EXISTS `ix_mps_migrations` (
  `version` int NOT NULL,
  `checksum` varchar(64) NOT NULL,
  `applied_at` bigint NOT NULL,
  PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 02. Запросы на изменение данных и защита от повторного выполнения
CREATE TABLE IF NOT EXISTS `ix_mps_operations` (
  `schema_id` varchar(64) NOT NULL,
  `actor_id` bigint NOT NULL,
  `request_id` varchar(64) NOT NULL,
  `payload_digest` varchar(64) NOT NULL,
  `result_revision` bigint NOT NULL,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`schema_id`,`actor_id`,`request_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 03. Версии настроек
CREATE TABLE IF NOT EXISTS `ix_mps_settings` (
  `schema_id` varchar(64) NOT NULL,
  `setting_key` varchar(64) NOT NULL,
  `revision` bigint NOT NULL,
  `setting_value` int NOT NULL,
  PRIMARY KEY (`schema_id`,`setting_key`,`revision`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 04. Личные дела и текущие назначения персонажей
CREATE TABLE IF NOT EXISTS `ix_mps_personnel` (
  `schema_id` varchar(64) NOT NULL,
  `character_id` bigint NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `rank_id` varchar(64) DEFAULT NULL,
  `unit_id` varchar(64) DEFAULT NULL,
  `position_id` varchar(64) DEFAULT NULL,
  `rank_since` bigint DEFAULT NULL,
  `joined_at` bigint DEFAULT NULL,
  `revision` bigint NOT NULL,
  PRIMARY KEY (`schema_id`,`character_id`),
  KEY `ix_mps_rs_members` (`schema_id`,`faction_id`,`unit_id`,`character_id`),
  CONSTRAINT `ix_mps_personnel_chk_1` CHECK (((`position_id` is null) or (`unit_id` is not null)))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 05. Журнал кадровых событий
CREATE TABLE IF NOT EXISTS `ix_mps_events` (
  `schema_id` varchar(64) NOT NULL,
  `event_id` varchar(64) NOT NULL,
  `actor_id` bigint NOT NULL,
  `actor_name` varchar(255) NOT NULL,
  `request_id` varchar(64) NOT NULL,
  `event_type` varchar(64) NOT NULL,
  `target_id` bigint DEFAULT NULL,
  `target_name` varchar(255) DEFAULT NULL,
  `subject` varchar(128) NOT NULL,
  `before_value` text,
  `after_value` text,
  `reason` text NOT NULL,
  `occurred_at` bigint NOT NULL,
  PRIMARY KEY (`schema_id`,`event_id`),
  KEY `ix_mps_event_time` (`schema_id`,`occurred_at`,`event_id`),
  KEY `ix_mps_service_history` (`schema_id`,`target_id`,`occurred_at`,`event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 06. Версии справочника званий и начальное звание фракции
CREATE TABLE IF NOT EXISTS `ix_mps_rank_catalog` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `revision` bigint NOT NULL,
  `default_rank` varchar(64) DEFAULT NULL,
  PRIMARY KEY (`schema_id`,`faction_id`,`revision`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 07. Звания, старшинство и игровые допуски
CREATE TABLE IF NOT EXISTS `ix_mps_ranks` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `rank_id` varchar(64) NOT NULL,
  `name_ru` varchar(160) NOT NULL,
  `name_en` varchar(160) NOT NULL,
  `abbreviation` varchar(16) NOT NULL,
  `seniority` int NOT NULL,
  `category` varchar(96) NOT NULL,
  `description` text NOT NULL,
  `material` varchar(192) NOT NULL,
  `color_hex` varchar(7) NOT NULL,
  `permissions` text NOT NULL,
  `class_ids` text NOT NULL,
  `status_code` int NOT NULL,
  PRIMARY KEY (`schema_id`,`faction_id`,`rank_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 08. История изменения званий
CREATE TABLE IF NOT EXISTS `ix_mps_rank_history` (
  `schema_id` varchar(64) NOT NULL,
  `character_id` bigint NOT NULL,
  `revision` bigint NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `previous_rank` varchar(64) DEFAULT NULL,
  `new_rank` varchar(64) DEFAULT NULL,
  `changed_at` bigint NOT NULL,
  `event_id` varchar(64) NOT NULL,
  PRIMARY KEY (`schema_id`,`character_id`,`revision`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 09. Версии объектов системы подразделений
CREATE TABLE IF NOT EXISTS `ix_mps_rs_versions` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `object_key` varchar(96) NOT NULL,
  `revision` bigint NOT NULL,
  PRIMARY KEY (`schema_id`,`faction_id`,`object_key`,`revision`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 10. Подразделения и их подчинённость
CREATE TABLE IF NOT EXISTS `ix_mps_units` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `unit_id` varchar(64) NOT NULL,
  `parent_id` varchar(64) DEFAULT NULL,
  `unit_type` varchar(64) NOT NULL,
  `active` int NOT NULL,
  `accepting` int NOT NULL,
  `inherit_scope` int NOT NULL,
  `min_level` int NOT NULL,
  `classes` text NOT NULL,
  `actions` text NOT NULL,
  `labels` text NOT NULL,
  PRIMARY KEY (`schema_id`,`faction_id`,`unit_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 11. Должности и требования к назначению
CREATE TABLE IF NOT EXISTS `ix_mps_positions` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `position_id` varchar(64) NOT NULL,
  `unit_id` varchar(64) DEFAULT NULL,
  `unit_type` varchar(64) DEFAULT NULL,
  `active` int NOT NULL,
  `min_level` int NOT NULL,
  `classes` text NOT NULL,
  `actions` text NOT NULL,
  `labels` text NOT NULL,
  PRIMARY KEY (`schema_id`,`faction_id`,`position_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 12. Действующие командиры
CREATE TABLE IF NOT EXISTS `ix_mps_commanders` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `unit_id` varchar(64) NOT NULL,
  `character_id` bigint NOT NULL,
  PRIMARY KEY (`schema_id`,`faction_id`,`unit_id`),
  UNIQUE KEY `schema_id` (`schema_id`,`character_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 13. Временные полномочия
CREATE TABLE IF NOT EXISTS `ix_mps_delegations` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `unit_id` varchar(64) NOT NULL,
  `grantor_id` bigint NOT NULL,
  `recipient_id` bigint NOT NULL,
  `action_name` varchar(48) NOT NULL,
  `expires_at` bigint NOT NULL,
  PRIMARY KEY (`schema_id`,`faction_id`,`unit_id`,`recipient_id`,`action_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 14. Заявки и согласование переводов
CREATE TABLE IF NOT EXISTS `ix_mps_applications` (
  `schema_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `application_id` varchar(64) NOT NULL,
  `character_id` bigint NOT NULL,
  `owner_key` varchar(64) NOT NULL,
  `origin_id` varchar(64) DEFAULT NULL,
  `destination_id` varchar(64) NOT NULL,
  `status_code` varchar(16) NOT NULL,
  `slot_key` varchar(96) DEFAULT NULL,
  `kind` varchar(16) NOT NULL,
  `submitted_at` bigint NOT NULL,
  `expires_at` bigint NOT NULL,
  `profile_revision` bigint NOT NULL,
  `revision` bigint NOT NULL,
  `snapshot` text NOT NULL,
  `body` text NOT NULL,
  `decision` text,
  `decided_by` bigint DEFAULT NULL,
  `release_id` bigint DEFAULT NULL,
  `accept_id` bigint DEFAULT NULL,
  `transfer_plan` text NOT NULL,
  PRIMARY KEY (`schema_id`,`application_id`),
  UNIQUE KEY `schema_id` (`schema_id`,`slot_key`),
  KEY `ix_mps_rs_inbox` (`schema_id`,`faction_id`,`destination_id`,`status_code`,`submitted_at`),
  KEY `ix_mps_rs_sent` (`schema_id`,`character_id`,`submitted_at`),
  KEY `ix_mps_rs_spam` (`schema_id`,`owner_key`,`submitted_at`),
  KEY `ix_mps_rs_expiry` (`schema_id`,`status_code`,`expires_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 15. Последний известный класс персонажа
CREATE TABLE IF NOT EXISTS `ix_mps_observations` (
  `schema_id` varchar(64) NOT NULL,
  `character_id` bigint NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `class_id` varchar(128) DEFAULT NULL,
  `observed_at` bigint NOT NULL,
  PRIMARY KEY (`schema_id`,`character_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- 16. Очередь персональных уведомлений
CREATE TABLE IF NOT EXISTS `ix_mps_notices` (
  `schema_id` varchar(64) NOT NULL,
  `character_id` bigint NOT NULL,
  `created_at` bigint NOT NULL,
  `event_id` varchar(64) NOT NULL,
  `faction_id` varchar(128) NOT NULL,
  `messages` text NOT NULL,
  PRIMARY KEY (`schema_id`,`character_id`,`created_at`,`event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- Контрольные суммы соответствуют миграциям 001–004 плагина.
INSERT INTO ix_mps_migrations (version, checksum, applied_at)
SELECT 1, '8f50f5b2706672223313eb492c86f98d94f9e1350509e4fcba0560bd713aab1c', UNIX_TIMESTAMP() WHERE @mps_new_install = 1
UNION ALL
SELECT 2, '52995d5bb819da685a037ec995c19636fd97d2eef48f3074d7235f232343b9f0', UNIX_TIMESTAMP() WHERE @mps_new_install = 1
UNION ALL
SELECT 3, 'c007235611ad4e40d92d42e3e36f5ae5792872c632f031c5e1f53cdca713a7fa', UNIX_TIMESTAMP() WHERE @mps_new_install = 1
UNION ALL
SELECT 4, 'b59ad6a47e4380cc94c3b67ed603d0d6ca4edbc06fd66ede7362c9714ddd4406', UNIX_TIMESTAMP() WHERE @mps_new_install = 1;
SET @mps_new_install = NULL;

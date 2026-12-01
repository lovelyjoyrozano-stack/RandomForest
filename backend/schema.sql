-- PostgreSQL schema (reference). Generated from app/models.py.
-- The app creates missing tables/columns itself at startup (AUTO_CREATE_TABLES=true);
-- use this file if you prefer to manage the schema by hand.

CREATE TABLE users (
	user_id SERIAL NOT NULL, 
	full_name VARCHAR(150) NOT NULL, 
	username VARCHAR(50) NOT NULL,
	email VARCHAR(254), 
	password VARCHAR(255) NOT NULL, 
	role VARCHAR(20) NOT NULL, 
	created_at TIMESTAMP WITHOUT TIME ZONE, 
	PRIMARY KEY (user_id)
);

CREATE UNIQUE INDEX ix_users_username ON users (username);
CREATE UNIQUE INDEX ix_users_email ON users (email) WHERE email IS NOT NULL;

CREATE TABLE farms (
	farm_id SERIAL NOT NULL, 
	farmer_id INTEGER NOT NULL, 
	farm_code VARCHAR(50) NOT NULL, 
	farm_name VARCHAR(150) NOT NULL, 
	crop_type VARCHAR(100) NOT NULL DEFAULT 'Rice',
	location VARCHAR(255) NOT NULL, 
	status VARCHAR(20) NOT NULL, 
	area_hectares FLOAT, 
	planting_date DATE,
	city VARCHAR(100), 
	created_at TIMESTAMP WITHOUT TIME ZONE, 
	PRIMARY KEY (farm_id), 
	FOREIGN KEY(farmer_id) REFERENCES users (user_id), 
	UNIQUE (farm_code)
);

CREATE INDEX ix_farms_farmer_id ON farms (farmer_id);

CREATE TABLE climate_readings (
	reading_id SERIAL NOT NULL, 
	farm_id INTEGER NOT NULL, 
	temperature FLOAT NOT NULL, 
	rainfall FLOAT NOT NULL, 
	humidity FLOAT NOT NULL, 
	wind_speed_ms FLOAT, 
	weather_condition VARCHAR(100), 
	rain_probability FLOAT NOT NULL, 
	created_at TIMESTAMP WITHOUT TIME ZONE, 
	PRIMARY KEY (reading_id), 
	FOREIGN KEY(farm_id) REFERENCES farms (farm_id)
);

CREATE INDEX ix_climate_readings_farm_id ON climate_readings (farm_id);

CREATE TABLE productivity_records (
	record_id SERIAL NOT NULL, 
	farm_id INTEGER NOT NULL, 
	crop_name VARCHAR(100) NOT NULL, 
	harvested_sacks INTEGER NOT NULL, 
	sold_sacks INTEGER NOT NULL, 
	price_per_sack NUMERIC(12, 2) NOT NULL, 
	production_cost NUMERIC(14, 2) NOT NULL, 
	planting_date DATE,
	harvest_date DATE NOT NULL, 
	created_at TIMESTAMP WITHOUT TIME ZONE, 
	PRIMARY KEY (record_id), 
	FOREIGN KEY(farm_id) REFERENCES farms (farm_id)
);

CREATE INDEX ix_productivity_farm_date ON productivity_records (farm_id, harvest_date);

CREATE TABLE IF NOT EXISTS yield_prediction_history (
    prediction_id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    farm_id INTEGER NOT NULL REFERENCES farms(farm_id) ON DELETE CASCADE,
    crop_type VARCHAR(100) NOT NULL,
    area_hectares DOUBLE PRECISION NOT NULL,
    temperature DOUBLE PRECISION NOT NULL,
    rainfall DOUBLE PRECISION NOT NULL,
    humidity DOUBLE PRECISION NOT NULL,
    readings_used INTEGER,
    climate_days_used INTEGER,
    rainfall_days_used INTEGER,
    climate_observation_start TIMESTAMP WITHOUT TIME ZONE,
    climate_observation_end TIMESTAMP WITHOUT TIME ZONE,
    predicted_sacks_per_hectare DOUBLE PRECISION NOT NULL,
    predicted_total_sacks DOUBLE PRECISION NOT NULL,
    range_low_total_sacks DOUBLE PRECISION,
    range_high_total_sacks DOUBLE PRECISION,
    yield_model_version VARCHAR(64),
    yield_model_training_records INTEGER,
    yield_model_source VARCHAR(32),
    price_per_sack DOUBLE PRECISION,
    production_cost DOUBLE PRECISION,
    projected_profit DOUBLE PRECISION,
    planting_date DATE,
    predicted_duration_days INTEGER,
    estimated_harvest_date DATE,
    harvest_duration_status VARCHAR(32),
    harvest_duration_model_version VARCHAR(64),
    harvest_duration_training_records INTEGER,
    next_predicted_sacks_per_hectare DOUBLE PRECISION,
    next_predicted_total_sacks DOUBLE PRECISION,
    next_predicted_duration_days INTEGER,
    next_planting_date DATE,
    next_harvest_date DATE,
    next_season_climate_basis VARCHAR(64),
    next_climate_source_harvest_date DATE,
    next_planting_basis VARCHAR(64),
    created_at TIMESTAMP WITHOUT TIME ZONE NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_yield_prediction_history_user_id ON yield_prediction_history(user_id);
CREATE INDEX IF NOT EXISTS ix_yield_prediction_history_farm_id ON yield_prediction_history(farm_id);

-- Additive migration for actual planting dates and saved ML forecast outputs.
-- Existing harvest and prediction rows are preserved; old dates remain NULL.
ALTER TABLE productivity_records ADD COLUMN IF NOT EXISTS planting_date DATE;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS predicted_duration_days INTEGER;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS estimated_harvest_date DATE;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS harvest_duration_status VARCHAR(32);
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS harvest_duration_model_version VARCHAR(64);
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS harvest_duration_training_records INTEGER;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS range_low_total_sacks DOUBLE PRECISION;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS range_high_total_sacks DOUBLE PRECISION;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS yield_model_version VARCHAR(64);
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS yield_model_training_records INTEGER;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS yield_model_source VARCHAR(32);
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS readings_used INTEGER;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS climate_days_used INTEGER;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS rainfall_days_used INTEGER;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS climate_observation_start TIMESTAMP WITHOUT TIME ZONE;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS climate_observation_end TIMESTAMP WITHOUT TIME ZONE;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_predicted_sacks_per_hectare DOUBLE PRECISION;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_predicted_total_sacks DOUBLE PRECISION;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_predicted_duration_days INTEGER;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_planting_date DATE;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_harvest_date DATE;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_season_climate_basis VARCHAR(64);
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_climate_source_harvest_date DATE;
ALTER TABLE yield_prediction_history ADD COLUMN IF NOT EXISTS next_planting_basis VARCHAR(64);

CREATE TABLE planting_assessments (
	assessment_id SERIAL NOT NULL, 
	farm_id INTEGER NOT NULL, 
	reading_id INTEGER NOT NULL, 
	planting_status VARCHAR(20) NOT NULL, 
	reason TEXT NOT NULL, 
	created_at TIMESTAMP WITHOUT TIME ZONE, 
	PRIMARY KEY (assessment_id), 
	FOREIGN KEY(farm_id) REFERENCES farms (farm_id), 
	FOREIGN KEY(reading_id) REFERENCES climate_readings (reading_id)
);

CREATE INDEX ix_planting_assessments_farm_id ON planting_assessments (farm_id);

CREATE TABLE password_reset_tokens (
    reset_id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    token_hash VARCHAR(64) NOT NULL UNIQUE,
    expires_at TIMESTAMP WITHOUT TIME ZONE NOT NULL,
    used BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMP WITHOUT TIME ZONE NOT NULL
);
CREATE INDEX ix_password_reset_tokens_user_id ON password_reset_tokens (user_id);
CREATE UNIQUE INDEX ix_password_reset_tokens_token_hash ON password_reset_tokens (token_hash);

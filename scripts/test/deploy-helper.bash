run_deploy() {
    run env APP_DIR="$app_dir" SERVICE=app CONTAINER=app IMAGE="$image" \
        HEALTH_URL=http://127.0.0.1:3000/ "$@" \
        bash "$BATS_TEST_DIRNAME/../lib/release-app.sh"
}

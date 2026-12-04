#!/usr/bin/env bash
# MARS Cross-Service Scanner: Event-Driven / Message Brokers (Polyglot, Zero Infra Required)
# Detects topic/queue/channel producers & consumers across Kafka, RabbitMQ, NATS, Redis Pub/Sub, SQS, PubSub.

scan_event_relations() {
    local db="$1"
    local root_dir="$2"
    shift 2
    local services=("$@")

    local svc repo_path code_files raw_events sql_batch
    # Pass 1: Extract event producers & consumers from source files
    for svc in "${services[@]}"; do
        repo_path=$(active_repo_path "$svc")
        [ -d "$repo_path" ] || continue

        code_files=$(mktemp)
        raw_events=$(mktemp)
        sql_batch=$(mktemp)

        list_service_code_files "$repo_path" > "$code_files"

        if [ -s "$code_files" ]; then
            tr '\n' '\0' < "$code_files" | xargs -0 awk '
                function extract_topic(s,    t) {
                    if (match(s, /"[a-zA-Z0-9._:-]+"/)) {
                        t = substr(s, RSTART + 1, RLENGTH - 2)
                        if (length(t) >= 3 && t ~ /[._:-]/ && t !~ /^https?:/ && t !~ /^\//) return t
                    }
                    if (match(s, /\x27[a-zA-Z0-9._:-]+\x27/)) {
                        t = substr(s, RSTART + 1, RLENGTH - 2)
                        if (length(t) >= 3 && t ~ /[._:-]/ && t !~ /^https?:/ && t !~ /^\//) return t
                    }
                    return ""
                }
                {
                    line = $0
                    if (line ~ /(\.|::)(publish|Publish|produce|Produce|emit|Emit|sendMessage|SendMessage|convertAndSend|SendToTopic|PublishEvent|dispatch)[[:space:]]*\(/ ||
                        line ~ /(kafkaTemplate|producer|broker|pubsub|rabbitmq|amqp|nats|eventBus)\.(send|Send|publish|Publish|produce|Produce|emit|Emit)[[:space:]]*\(/) {
                        t = extract_topic(line)
                        if (t != "") printf "%s\t%d\tevent_pub\t%s\n", FILENAME, FNR, t
                    }
                    if (line ~ /(\.|::)(subscribe|Subscribe|consume|Consume|QueueSubscribe|ConsumeTopic|listen)[[:space:]]*\(/ ||
                        line ~ /@(KafkaListener|RabbitListener|EventPattern|MessagePattern|SqsListener|EventListener|Subscribe)[[:space:]]*\(/ ||
                        line ~ /(consumer|subscriber|broker|pubsub|rabbitmq|amqp|nats|eventBus)\.(subscribe|Subscribe|consume|Consume|on|On|listen)[[:space:]]*\(/) {
                        t = extract_topic(line)
                        if (t != "") printf "%s\t%d\tevent_sub\t%s\n", FILENAME, FNR, t
                    }
                }
            ' 2>/dev/null > "$raw_events" || true
        fi

        if [ -s "$raw_events" ]; then
            {
                echo "BEGIN TRANSACTION;"
                awk -F '\t' -v svc="$svc" -v prefix="${repo_path}/" '
                    function esc(s) { gsub(/\x27/, "\x27\x27", s); return s }
                    {
                        fpath = $1
                        sub("^" prefix, "", fpath)
                        lnum = $2 + 0
                        kind = $3
                        topic = $4
                        meth = (kind == "event_pub" ? "PUB" : "SUB")
                        key = kind "|" topic
                        if (seen[key]++) next
                        printf "INSERT INTO endpoints(service, protocol, identifier, method, file_path, line_num) SELECT \x27%s\x27, \x27%s\x27, \x27%s\x27, \x27%s\x27, \x27%s\x27, %d WHERE NOT EXISTS (SELECT 1 FROM endpoints WHERE service=\x27%s\x27 AND protocol=\x27%s\x27 AND identifier=\x27%s\x27 AND method=\x27%s\x27);\n",
                            esc(svc), esc(kind), esc(topic), esc(meth), esc(fpath), lnum, esc(svc), esc(kind), esc(topic), esc(meth)
                    }
                ' "$raw_events"
                echo "COMMIT;"
            } > "$sql_batch"
            sqlite3 "$db" < "$sql_batch"
        fi

        rm -f "$code_files" "$raw_events" "$sql_batch"
    done

    # Pass 2: Join publishers -> subscribers on matching topic across distinct services
    local matches_file
    matches_file=$(mktemp)
    sqlite3 -separator $'\t' "$db" "
        SELECT DISTINCT p.service, c.service, p.identifier, p.file_path
        FROM endpoints p
        JOIN endpoints c
          ON p.identifier = c.identifier
         AND p.service != c.service
        WHERE p.protocol = 'event_pub'
          AND c.protocol = 'event_sub';
    " > "$matches_file"

    if [ -s "$matches_file" ]; then
        local pub_svc sub_svc matched_topic pub_file
        while IFS=$'\t' read -r pub_svc sub_svc matched_topic pub_file; do
            [ -z "$pub_svc" ] || [ -z "$sub_svc" ] && continue
            graph_db_upsert_edge "$db" "$pub_svc" "$sub_svc" "event_flow" "topic:${matched_topic}" "$pub_file" "high" "auto"
        done < "$matches_file"
    fi

    rm -f "$matches_file"
}

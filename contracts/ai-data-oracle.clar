;; AIOra - AI Data Oracle Smart Contract
;; Provides on-chain verified AI model outputs with integrity verification

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ORACLE-NOT-REGISTERED (err u101))
(define-constant ERR-INVALID-DATA (err u102))
(define-constant ERR-DATA-NOT-FOUND (err u103))
(define-constant ERR-ORACLE-ALREADY-REGISTERED (err u104))
(define-constant ERR-INVALID-REPUTATION (err u105))
(define-constant ERR-INSUFFICIENT-REPUTATION (err u106))
(define-constant ERR-ORACLE-SUSPENDED (err u107))
(define-constant ERR-INVALID-MODEL-ID (err u108))
(define-constant ERR-HASH-MISMATCH (err u109))

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Minimum reputation required for oracle operations
(define-constant MIN-REPUTATION u50)

;; Data structures
(define-map oracles 
    { oracle-address: principal }
    {
        name: (string-ascii 50),
        reputation-score: uint,
        total-submissions: uint,
        successful-verifications: uint,
        registration-block: uint,
        is-active: bool,
        is-suspended: bool
    }
)

(define-map ai-outputs
    { output-id: uint }
    {
        oracle-address: principal,
        model-id: (string-ascii 100),
        input-hash: (buff 32),
        output-data: (string-utf8 500),
        output-hash: (buff 32),
        verification-hash: (buff 32),
        timestamp: uint,
        block-height: uint,
        confidence-score: uint,
        is-verified: bool,
        verification-count: uint
    }
)

(define-map model-configs
    { model-id: (string-ascii 100) }
    {
        owner: principal,
        name: (string-utf8 100),
        description: (string-utf8 200),
        version: (string-ascii 20),
        is-active: bool,
        min-confidence: uint,
        created-at: uint
    }
)

(define-map verifications
    { output-id: uint, verifier: principal }
    {
        verification-result: bool,
        verification-timestamp: uint,
        verification-notes: (string-utf8 200)
    }
)

(define-map oracle-model-permissions
    { oracle-address: principal, model-id: (string-ascii 100) }
    { is-authorized: bool, granted-at: uint }
)

;; Data variables
(define-data-var next-output-id uint u1)
(define-data-var total-oracles uint u0)
(define-data-var total-outputs uint u0)
(define-data-var contract-paused bool false)

;; Private functions
(define-private (is-contract-owner (address principal))
    (is-eq address CONTRACT-OWNER)
)

(define-private (is-oracle-registered (oracle-addr principal))
    (is-some (map-get? oracles { oracle-address: oracle-addr }))
)

(define-private (is-oracle-active (oracle-addr principal))
    (match (map-get? oracles { oracle-address: oracle-addr })
        oracle-info (and (get is-active oracle-info) (not (get is-suspended oracle-info)))
        false
    )
)

(define-private (has-sufficient-reputation (oracle-addr principal))
    (match (map-get? oracles { oracle-address: oracle-addr })
        oracle-info (>= (get reputation-score oracle-info) MIN-REPUTATION)
        false
    )
)

(define-private (calculate-reputation-update (current-score uint) (is-successful bool))
    (if is-successful
        (+ current-score u5)
        (if (> current-score u5) (- current-score u5) u0)
    )
)

(define-private (validate-hash (data (string-utf8 500)) (provided-hash (buff 32)))
    (is-eq (sha256 (unwrap-panic (to-consensus-buff? data))) provided-hash)
)

(define-private (is-model-active (model-id (string-ascii 100)))
    (match (map-get? model-configs { model-id: model-id })
        model-info (get is-active model-info)
        false
    )
)

(define-private (has-model-permission (oracle-addr principal) (model-id (string-ascii 100)))
    (match (map-get? oracle-model-permissions { oracle-address: oracle-addr, model-id: model-id })
        permission (get is-authorized permission)
        false
    )
)

;; Read-only functions
(define-read-only (get-oracle-info (oracle-addr principal))
    (map-get? oracles { oracle-address: oracle-addr })
)

(define-read-only (get-ai-output (output-id uint))
    (map-get? ai-outputs { output-id: output-id })
)

(define-read-only (get-model-config (model-id (string-ascii 100)))
    (map-get? model-configs { model-id: model-id })
)

(define-read-only (get-verification (output-id uint) (verifier principal))
    (map-get? verifications { output-id: output-id, verifier: verifier })
)

(define-read-only (get-contract-stats)
    {
        total-oracles: (var-get total-oracles),
        total-outputs: (var-get total-outputs),
        next-output-id: (var-get next-output-id),
        is-paused: (var-get contract-paused)
    }
)

(define-read-only (get-oracle-reputation (oracle-addr principal))
    (match (map-get? oracles { oracle-address: oracle-addr })
        oracle-info (some (get reputation-score oracle-info))
        none
    )
)

(define-read-only (verify-output-integrity (output-id uint) (expected-hash (buff 32)))
    (match (map-get? ai-outputs { output-id: output-id })
        output-info (is-eq (get output-hash output-info) expected-hash)
        false
    )
)

;; Public functions
(define-public (register-oracle (name (string-ascii 50)))
    (let (
        (caller tx-sender)
    )
        (asserts! (not (is-oracle-registered caller)) ERR-ORACLE-ALREADY-REGISTERED)
        (asserts! (> (len name) u0) ERR-INVALID-DATA)
        
        (map-set oracles
            { oracle-address: caller }
            {
                name: name,
                reputation-score: u100,
                total-submissions: u0,
                successful-verifications: u0,
                registration-block: stacks-block-height,
                is-active: true,
                is-suspended: false
            }
        )
        
        (var-set total-oracles (+ (var-get total-oracles) u1))
        (ok { oracle-address: caller, initial-reputation: u100 })
    )
)

(define-public (register-model 
    (model-id (string-ascii 100))
    (name (string-utf8 100))
    (description (string-utf8 200))
    (version (string-ascii 20))
    (min-confidence uint)
)
    (begin
        (asserts! (> (len model-id) u0) ERR-INVALID-MODEL-ID)
        (asserts! (is-none (map-get? model-configs { model-id: model-id })) ERR-INVALID-DATA)
        (asserts! (<= min-confidence u100) ERR-INVALID-DATA)
        
        (map-set model-configs
            { model-id: model-id }
            {
                owner: tx-sender,
                name: name,
                description: description,
                version: version,
                is-active: true,
                min-confidence: min-confidence,
                created-at: stacks-block-height
            }
        )
        
        (ok model-id)
    )
)

(define-public (grant-model-permission (oracle-addr principal) (model-id (string-ascii 100)))
    (let (
        (model-info (unwrap! (map-get? model-configs { model-id: model-id }) ERR-INVALID-MODEL-ID))
    )
        (asserts! (is-eq tx-sender (get owner model-info)) ERR-NOT-AUTHORIZED)
        (asserts! (is-oracle-registered oracle-addr) ERR-ORACLE-NOT-REGISTERED)
        
        (map-set oracle-model-permissions
            { oracle-address: oracle-addr, model-id: model-id }
            { is-authorized: true, granted-at: stacks-block-height }
        )
        
        (ok true)
    )
)

(define-public (submit-ai-output
    (model-id (string-ascii 100))
    (input-hash (buff 32))
    (output-data (string-utf8 500))
    (confidence-score uint)
)
    (let (
        (caller tx-sender)
        (output-id (var-get next-output-id))
        (output-hash (sha256 (unwrap-panic (to-consensus-buff? output-data))))
        (verification-hash (sha256 (concat input-hash output-hash)))
        (model-info (unwrap! (map-get? model-configs { model-id: model-id }) ERR-INVALID-MODEL-ID))
    )
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (is-oracle-active caller) ERR-ORACLE-NOT-REGISTERED)
        (asserts! (has-sufficient-reputation caller) ERR-INSUFFICIENT-REPUTATION)
        (asserts! (is-model-active model-id) ERR-INVALID-MODEL-ID)
        (asserts! (has-model-permission caller model-id) ERR-NOT-AUTHORIZED)
        (asserts! (<= confidence-score u100) ERR-INVALID-DATA)
        (asserts! (>= confidence-score (get min-confidence model-info)) ERR-INVALID-DATA)
        (asserts! (> (len output-data) u0) ERR-INVALID-DATA)
        
        (map-set ai-outputs
            { output-id: output-id }
            {
                oracle-address: caller,
                model-id: model-id,
                input-hash: input-hash,
                output-data: output-data,
                output-hash: output-hash,
                verification-hash: verification-hash,
                timestamp: stacks-block-height,
                block-height: stacks-block-height,
                confidence-score: confidence-score,
                is-verified: false,
                verification-count: u0
            }
        )
        
        ;; Update oracle stats
        (map-set oracles
            { oracle-address: caller }
            (merge (unwrap-panic (map-get? oracles { oracle-address: caller }))
                  { total-submissions: (+ (get total-submissions (unwrap-panic (map-get? oracles { oracle-address: caller }))) u1) })
        )
        
        (var-set next-output-id (+ output-id u1))
        (var-set total-outputs (+ (var-get total-outputs) u1))
        
        (ok {
            output-id: output-id,
            verification-hash: verification-hash,
            timestamp: stacks-block-height
        })
    )
)

(define-public (verify-ai-output (output-id uint) (is-valid bool) (notes (string-utf8 200)))
    (let (
        (caller tx-sender)
        (output-info (unwrap! (map-get? ai-outputs { output-id: output-id }) ERR-DATA-NOT-FOUND))
        (oracle-addr (get oracle-address output-info))
    )
        (asserts! (is-oracle-registered caller) ERR-ORACLE-NOT-REGISTERED)
        (asserts! (has-sufficient-reputation caller) ERR-INSUFFICIENT-REPUTATION)
        (asserts! (not (is-eq caller oracle-addr)) ERR-NOT-AUTHORIZED)
        
        ;; Record verification
        (map-set verifications
            { output-id: output-id, verifier: caller }
            {
                verification-result: is-valid,
                verification-timestamp: stacks-block-height,
                verification-notes: notes
            }
        )
        
        ;; Update output verification count
        (map-set ai-outputs
            { output-id: output-id }
            (merge output-info
                  { verification-count: (+ (get verification-count output-info) u1),
                    is-verified: (or (get is-verified output-info) is-valid) })
        )
        
        ;; Update oracle reputation
        (let (
            (oracle-info (unwrap-panic (map-get? oracles { oracle-address: oracle-addr })))
            (new-reputation (calculate-reputation-update (get reputation-score oracle-info) is-valid))
        )
            (map-set oracles
                { oracle-address: oracle-addr }
                (merge oracle-info
                      { reputation-score: new-reputation,
                        successful-verifications: (if is-valid 
                            (+ (get successful-verifications oracle-info) u1)
                            (get successful-verifications oracle-info)) })
            )
        )
        
        (ok { verified: is-valid, new-verification-count: (+ (get verification-count output-info) u1) })
    )
)

(define-public (update-oracle-status (oracle-addr principal) (is-active bool) (is-suspended bool))
    (let (
        (oracle-info (unwrap! (map-get? oracles { oracle-address: oracle-addr }) ERR-ORACLE-NOT-REGISTERED))
    )
        (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
        
        (map-set oracles
            { oracle-address: oracle-addr }
            (merge oracle-info { is-active: is-active, is-suspended: is-suspended })
        )
        
        (ok { oracle-address: oracle-addr, is-active: is-active, is-suspended: is-suspended })
    )
)

(define-public (pause-contract)
    (begin
        (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
        (var-set contract-paused true)
        (ok true)
    )
)

(define-public (unpause-contract)
    (begin
        (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
        (var-set contract-paused false)
        (ok true)
    )
)

(define-public (update-model-status (model-id (string-ascii 100)) (is-active bool))
    (let (
        (model-info (unwrap! (map-get? model-configs { model-id: model-id }) ERR-INVALID-MODEL-ID))
    )
        (asserts! (is-eq tx-sender (get owner model-info)) ERR-NOT-AUTHORIZED)
        
        (map-set model-configs
            { model-id: model-id }
            (merge model-info { is-active: is-active })
        )
        
        (ok { model-id: model-id, is-active: is-active })
    )
)

;; title: ai-data-oracle
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;


// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/security/Pausable.sol";

interface IERC20 {
    function transferFrom(address sender, address recipient, uint256 amount) external returns (bool);
    function transfer(address recipient, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

contract AuroraRiskV3 is Ownable, ReentrancyGuard, Pausable {
    using SafeMath for uint256;

    IERC20 public FIXED_DEATHCOIN;
    uint256 public immutable FIXED_COTA = 285; // 2.85x
    uint256 public immutable FIXED_STAKE_MINIMO = 5000 * (10**18); // 5000 DC
    uint256 public immutable FIXED_LIMITE_POOL = 50000000 * (10**18); // 50M DC
    uint256 public immutable FIXED_DATA_FIM_CONTRATO;
    bytes32 public immutable FIXED_ALVO_HASH_ID = 0x1f98d697818e6c70f3f20f01a35e7a9b6c000412b1d319e7a2b904c107f9d341;
    address public WEAVER_ENDERECO;
    address public ORACULO_ENDERECO;
    uint256 public POOL_ATUAL;
    bool public EVENTO_CONFIRMADO = false;
    bool public CONTRATO_ENCERRADO = false;
    mapping(address => uint256) public APOSTAS;
    address[] public APOSTADORES;

    event ContratoImplantado(address indexed vendedor, uint256 cotaFixa, bytes32 alvoHashID, uint256 dataFim, uint256 timestampImplantacao, uint256 blockNumber);
    event ApostaRecebida(address indexed apostador, uint256 valorApostado, uint256 poolAtual, uint256 timestampAposta, uint256 blockNumber, uint256 stakeMinimo, uint256 limitePool);
    event EventoVerificado(bytes32 indexed alvoHashID, uint256 dataEvento, address oraculo, uint256 timestampVerificacao, uint256 blockNumber);
    event PagamentoEfetuado(address indexed apostador, uint256 valorRecebido, uint256 valorApostado, uint256 cotaAplicada, uint256 timestampPagamento, uint256 blockNumber);
    event ContratoEncerrado(uint256 valorTotalDistribuido, uint256 timestampEncerramento, uint256 blockNumber);
    event ContratoPausado(uint256 timestampPausa, uint256 blockNumber);
    event ContratoDespausado(uint256 timestampDespausa, uint256 blockNumber);
    event PoolAniquilado(uint256 valorQueimado, uint256 timestampQueima, uint256 blockNumber);

    constructor(address _deathcoin, address _oraculo, uint256 _dataFim) {
        require(_deathcoin != address(0), "Endereco do token invalido");
        require(_oraculo != address(0), "Endereco do oraculo invalido");
        require(_dataFim > block.timestamp, "Data fim invalida");
        FIXED_DEATHCOIN = IERC20(_deathcoin);
        WEAVER_ENDERECO = msg.sender;
        ORACULO_ENDERECO = _oraculo;
        FIXED_DATA_FIM_CONTRATO = _dataFim;
        emit ContratoImplantado(WEAVER_ENDERECO, FIXED_COTA, FIXED_ALVO_HASH_ID, FIXED_DATA_FIM_CONTRATO, block.timestamp, block.number);
    }

    function fazerAposta(uint256 _quantidade) public nonReentrant whenNotPaused {
        require(!CONTRATO_ENCERRADO, "Contrato encerrado.");
        require(!EVENTO_CONFIRMADO, "Evento ja verificado.");
        require(block.timestamp < FIXED_DATA_FIM_CONTRATO, "Prazo para aposta expirado.");
        require(_quantidade >= FIXED_STAKE_MINIMO, "Aposta minima: 5000 DC.");
        require(POOL_ATUAL + _quantidade <= FIXED_LIMITE_POOL, "Limite do Pool atingido.");
        require(FIXED_DEATHCOIN.transferFrom(msg.sender, address(this), _quantidade), "Falha na transferencia DC.");
        require(msg.sender != address(0), "Endereco de apostador invalido");
        if (APOSTAS[msg.sender] == 0) {
            APOSTADORES.push(msg.sender);
        }
        APOSTAS[msg.sender] = APOSTAS[msg.sender].add(_quantidade);
        POOL_ATUAL = POOL_ATUAL.add(_quantidade);
        emit ApostaRecebida(msg.sender, _quantidade, POOL_ATUAL, block.timestamp, block.number, FIXED_STAKE_MINIMO, FIXED_LIMITE_POOL);
    }

    function confirmarEvento() public nonReentrant whenNotPaused {
        require(msg.sender == ORACULO_ENDERECO, "Chamada nao autorizada.");
        require(!CONTRATO_ENCERRADO, "Contrato ja encerrado.");
        require(!EVENTO_CONFIRMADO, "Evento ja confirmado.");
        require(block.timestamp <= FIXED_DATA_FIM_CONTRATO, "Evento fora do prazo.");
        require(!estaQueimado(), "Pool ja evaporou.");
        EVENTO_CONFIRMADO = true;
        emit EventoVerificado(FIXED_ALVO_HASH_ID, block.timestamp, msg.sender, block.timestamp, block.number);
        _distribuirPagamentos();
    }

    function _distribuirPagamentos() private {
        uint256 valorTotalDistribuido = 0;
        for (uint256 i = 0; i < APOSTADORES.length; i++) {
            address apostador = APOSTADORES[i];
            uint256 valorApostado = APOSTAS[apostador];
            if (valorApostado > 0) {
                uint256 valorRecebido = valorApostado.mul(FIXED_COTA).div(100);
                require(FIXED_DEATHCOIN.transfer(apostador, valorRecebido), "Falha no pagamento.");
                valorTotalDistribuido = valorTotalDistribuido.add(valorRecebido);
                emit PagamentoEfetuado(apostador, valorRecebido, valorApostado, FIXED_COTA, block.timestamp, block.number);
            }
        }
        CONTRATO_ENCERRADO = true;
        emit ContratoEncerrado(valorTotalDistribuido, block.timestamp, block.number);
    }

    function pause() public onlyOwner {
        _pause();
        emit ContratoPausado(block.timestamp, block.number);
    }

    function unpause() public onlyOwner {
        _unpause();
        emit ContratoDespausado(block.timestamp, block.number);
    }

    function estaQueimado() public view returns (bool) {
        return block.timestamp >= FIXED_DATA_FIM_CONTRATO && !EVENTO_CONFIRMADO;
    }

    function queimarPool() public onlyOwner nonReentrant {
        require(estaQueimado(), "Ainda nao evaporou.");
        require(!CONTRATO_ENCERRADO, "Contrato ja finalizado.");
        uint256 valorQueimado = POOL_ATUAL;
        POOL_ATUAL = 0;
        for (uint256 i = 0; i < APOSTADORES.length; i++) {
            APOSTAS[APOSTADORES[i]] = 0; // Zera apostas
        }
        delete APOSTADORES; // Limpa lista
        emit PoolAniquilado(valorQueimado, block.timestamp, block.number);
        CONTRATO_ENCERRADO = true; // Fecha o jogo
    }
}
